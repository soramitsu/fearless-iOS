import Foundation
import os
import XCTest
@testable import TonConnect

/// URLSession exercises these test-only POST responses locally. Each case has its own trace id.
private final class RetryProtocol: URLProtocol {
    static let posts = OSAllocatedUnfairLock(initialState: [String: [Data]]())

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let traceID = try XCTUnwrap(query.first { $0.name == "trace_id" }?.value)
            let scenario = try XCTUnwrap(query.first { $0.name == "topic" }?.value)
            let body: Data
            if let data = request.httpBody { body = data }
            else {
                let stream = try XCTUnwrap(request.httpBodyStream)
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 2048)
                let length = stream.read(&buffer, maxLength: buffer.count)
                guard length > 0 else { throw URLError(.cannotDecodeContentData) }
                body = Data(buffer.prefix(length))
            }
            let attempt = Self.posts.withLock {
                $0[traceID, default: []].append(body)
                return $0[traceID, default: []].count
            }
            let status: Int
            switch scenario {
            case "recover": status = attempt == 1 ? 429 : (attempt == 2 ? 503 : 200)
            case "invalid": status = 403
            default: status = 429
            }
            let headers = scenario == "cooldown" ? ["Retry-After": "120"] : nil
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

@MainActor
final class TonBridgeRetryTests: XCTestCase {
    private func bridge(wait: @escaping @Sendable (Duration) async throws -> Void = { _ in }) -> TonHTTPBridge {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RetryProtocol.self]
        return TonHTTPBridge(configuration: config, wait: wait)
    }

    func testThrottledPostReusesEncryptedEnvelopeAndStopsAtAttemptLimit() async throws {
        func run(_ name: String, expected: Int, success: Bool) async throws {
            let trace = UUID()
            let channel = try TonChannel(clientID: peerID)
            do {
                try await bridge().send(Data("event".utf8), channel: channel, topic: name, traceID: trace)
                XCTAssertTrue(success)
            } catch is TonHTTPBridge.HTTPFailure { XCTAssertFalse(success) }
            let bodies = try XCTUnwrap(RetryProtocol.posts.withLock { $0[trace.uuidString.lowercased()] })
            XCTAssertEqual(bodies.count, expected)
            XCTAssertEqual(Set(bodies).count, 1)
            XCTAssertNotNil(Data(base64Encoded: bodies[0]))
        }
        try await run("recover", expected: 3, success: true)
        try await run("always-throttled", expected: 3, success: false)
        try await run("invalid", expected: 1, success: false)
        try await run("cooldown", expected: 1, success: false)
    }

    func testServerAndNetworkFailuresHaveSelectiveBackoff() {
        func delay(_ status: Int, _ retryAfter: String? = nil) -> Duration? {
            TonHTTPBridge.retryDelay(for: TonHTTPBridge.HTTPFailure(status: status, retryAfter: retryAfter), attempt: 0)
        }
        XCTAssertEqual(delay(429), .seconds(6))
        XCTAssertEqual(delay(503, "8"), .seconds(8))
        XCTAssertNil(delay(429, "Sat, 01 Jan 2050 00:00:00 GMT"))
        for status in [400, 401, 403, 404, 413, 501] { XCTAssertNil(delay(status)) }
        XCTAssertEqual(TonHTTPBridge.retryDelay(for: URLError(.networkConnectionLost), attempt: 1), .seconds(2))
        XCTAssertNil(TonHTTPBridge.retryDelay(for: URLError(.cancelled), attempt: 0))
        XCTAssertNil(TonHTTPBridge.retryDelay(for: URLError(.serverCertificateUntrusted), attempt: 0))
    }

    func testCancellationDuringBackoffDoesNotPublishAgain() async throws {
        let paused = expectation(description: "Received throttling response")
        let bridge = bridge { _ in
            paused.fulfill()
            try await Task.sleep(for: .seconds(30))
        }
        let trace = UUID()
        let channel = try TonChannel(clientID: peerID)
        let post = Task { try await bridge.send(Data("event".utf8), channel: channel, topic: "cancel", traceID: trace) }
        await fulfillment(of: [paused], timeout: 3)
        post.cancel()
        do { try await post.value; XCTFail("A cancelled POST should stop") } catch is CancellationError { }
        let count = RetryProtocol.posts.withLock { $0[trace.uuidString.lowercased()]?.count }
        XCTAssertEqual(count, 1)
    }
}
