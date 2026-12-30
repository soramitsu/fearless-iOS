import Foundation
import TweetNacl
import XCTest
@testable import TonConnect

private final class FixtureProtocol: URLProtocol {
    static let message = Data(#"{"id":"1","method":"disconnect","params":[]}"#.utf8)
    static let peerSecret = Data(repeating: 7, count: 32)
    static let manifest = Data(#"{"name":"Shop","url":"https://shop.example"}"#.utf8)

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            let data: Data
            let type: String
            switch url.path {
            case "/manifest.json":
                XCTAssertEqual(url.host, "shop.example")
                data = Self.manifest
                type = "application/json"
            case "/large":
                data = Data(repeating: 1, count: 32_769)
                type = "application/json"
            case "/bridge/message", "/bridge/events":
                XCTAssertEqual(url.host, "bridge.tonapi.io")
                let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
                let query = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                let publicKey = try XCTUnwrap(query["client_id"].flatMap(Data.init(tonHex:)))
                let peer = try NaclBox.keyPair(fromSecretKey: Self.peerSecret)
                if url.path.hasSuffix("message") {
                    XCTAssertEqual(request.httpMethod, "POST")
                    XCTAssertEqual(query["to"], peer.publicKey.tonHex)
                    XCTAssertEqual(query["ttl"], "300")
                    XCTAssertEqual(query["topic"], "disconnect")
                    let body: Data
                    if let bytes = request.httpBody { body = bytes }
                    else {
                        let stream = try XCTUnwrap(request.httpBodyStream)
                        stream.open()
                        defer { stream.close() }
                        var buffer = [UInt8](repeating: 0, count: 2048)
                        let count = stream.read(&buffer, maxLength: buffer.count)
                        guard count > 0 else { throw URLError(.cannotDecodeRawData) }
                        body = Data(buffer.prefix(count))
                    }
                    let box = try XCTUnwrap(Data(base64Encoded: body))
                    let clear = try NaclBox.open(message: Data(box.dropFirst(24)), nonce: Data(box.prefix(24)),
                                                 publicKey: publicKey, secretKey: peer.secretKey)
                    XCTAssertEqual(clear, Self.message)
                    data = Data("{}".utf8)
                    type = "application/json"
                } else {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
                    XCTAssertEqual(query["last_event_id"], "4&tag=1")
                    let nonce = try NaclUtil.secureRandomData(count: 24)
                    let box = try nonce + NaclBox.box(message: Self.message, nonce: nonce, publicKey: publicKey, secretKey: peer.secretKey)
                    let envelope = try JSONSerialization.data(withJSONObject: ["from": peer.publicKey.tonHex, "message": box.base64EncodedString()])
                    let event = "id: 6\ndata: " + String(decoding: envelope, as: UTF8.self) + "\n\n"
                    data = Data(("id: 5\ndata: {}\n\n" + event).utf8)
                    type = "text/event-stream"
                }
            default: throw URLError(.badURL)
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                         headerFields: ["Content-Type": type, "Content-Length": String(data.count)]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

@MainActor
final class TonHTTPBridgeTests: XCTestCase {
    func testMacURLSessionSendsCiphertextAndReadsAuthenticatedSSE() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        let bridge = TonHTTPBridge(configuration: configuration)
        let manifestURL = try XCTUnwrap(URL(string: "https://shop.example/manifest.json"))
        let manifest = try await bridge.manifest(at: manifestURL)
        XCTAssertEqual(manifest, FixtureProtocol.manifest)
        do {
            _ = try await bridge.manifest(at: manifestURL.deletingLastPathComponent().appending(path: "large"))
            XCTFail("Refuse an oversized manifest response")
        } catch TonConnectError.unavailableManifest {}
        let peer = try NaclBox.keyPair(fromSecretKey: FixtureProtocol.peerSecret)
        let channel = try TonChannel(clientID: peer.publicKey.tonHex)
        try await bridge.send(FixtureProtocol.message, channel: channel, topic: "disconnect", traceID: nil)
        let event = expectation(description: "Authenticated bridge message")
        try await bridge.listen(channel: channel, after: "4&tag=1") { data, id in
            XCTAssertEqual(id, "6")
            XCTAssertEqual(data, FixtureProtocol.message)
            event.fulfill()
        }
        XCTAssertEqual(XCTWaiter.wait(for: [event], timeout: 0), .completed)
    }
}
