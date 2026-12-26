import Foundation
import ImageIO
import WebsiteQR
import TweetNacl
import XCTest
@testable import TonConnect

let peerID = "8cf5eb60d6a986bc081df060ac0dfc5fed7fcec7a6e1067b9e2a43afed733871"
let testAddress = "0:" + String(repeating: "ab", count: 32)

func link(_ base: String = "tc://", peer: String = peerID, proof: String? = nil,
          manifest: String = "https://shop.example/manifest.json", network: String? = nil) throws -> String {
    var items: [[String: String]] = [["name": "ton_addr"]]
    items[0]["network"] = network
    if let proof { items.append(["name": "ton_proof", "payload": proof]) }
    let wire = try JSONSerialization.data(withJSONObject: ["manifestUrl": manifest, "items": items])
    var parts = try XCTUnwrap(URLComponents(string: base))
    parts.queryItems = [.init(name: "v", value: "2"), .init(name: "id", value: peer),
                        .init(name: "r", value: String(decoding: wire, as: UTF8.self))]
    return try XCTUnwrap(parts.string)
}

final class TonConnectTests: XCTestCase {
    func testDenseWebsiteQRFromARealBrowserScreenshot() throws {
        // Original TONSWAP testnet pixels and position, with the surrounding website removed.
        let file = try XCTUnwrap(Bundle.module.url(forResource: "tonswap-testnet", withExtension: "png",
                                                   subdirectory: "Fixtures"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let fileCodes = try WebsiteQRCode.payloads(file: file)
        XCTAssertEqual(fileCodes.count, 1)
        XCTAssertEqual(try WebsiteQRCode.payloads(in: pixels), fileCodes)
        let request = try TonConnectRequest.parse(XCTUnwrap(fileCodes.first))
        XCTAssertEqual(request.manifestURL.absoluteString, "https://test.tonswap.org/tonconnect-manifest.json")
        XCTAssertEqual(request.requestedNetwork, .testnet)
    }

    func testTonSwapPinsOnlyTheExactTestnetOrigin() throws {
        let url = "https://TEST.tonswap.org:443/tonconnect-manifest.json"
        XCTAssertEqual(try TonConnectRequest.parse(link(manifest: url)).requestedNetwork, .testnet)
        XCTAssertEqual(try TonConnectRequest.parse(link(manifest: url, network: "-3")).requestedNetwork, .testnet)
        XCTAssertThrowsError(try TonConnectRequest.parse(link(manifest: url, network: "-239")))
        for other in ["https://test.tonswap.org:444/m", "https://test.tonswap.org.example/m", "https://tonswap.org/m"] {
            XCTAssertNil(try TonConnectRequest.parse(link(manifest: other)).requestedNetwork)
        }
    }

    func testBrowserAndUniversalLinksParseTheSameAddressRequest() throws {
        for base in ["tc://", "fearless-tc://", "fearless://ton-connect", "fearless:///ton-connect",
                     "https://fearlesswallet.io/ton-connect", "https://fearlesswallet.io/ton-connect/mac/",
                     "https://fearlesswallet.io/ton-connect/mac", "https://app.tonkeeper.com/ton-connect",
                     "https://app.tonkeeper.com/pro/ton-connect"] {
            let input = try link(base, proof: "one two+three").replacingOccurrences(of: "+", with: "%2B")
                .replacingOccurrences(of: "%20", with: "+")
            let request = try TonConnectRequest.parse(input)
            XCTAssertEqual(request.clientID, peerID)
            XCTAssertEqual(request.proofPayload, "one two+three")
            XCTAssertEqual(request.manifestURL.absoluteString, "https://shop.example/manifest.json")
        }
        for base in ["https://someone.example/ton-connect", "tc://misleading.example", "fearless://wc",
                     "https://app.tonkeeper.com.evil.example/pro/ton-connect", "https://app.tonkeeper.com/other/ton-connect",
                     "https://app.tonkeeper.com:444/pro/ton-connect"] {
            XCTAssertThrowsError(try TonConnectRequest.parse(link(base)))
        }
        let normal = try TonConnectRequest.parse(link())
        XCTAssertEqual(try TonConnectRequest.parse(link() + "&e=eyJtIjoic3QifQ"), normal)
        XCTAssertThrowsError(try TonConnectRequest.parse(link() + "&v=2"))
        XCTAssertThrowsError(try TonConnectRequest.parse(link(peer: String(repeating: "00", count: 32))))
        XCTAssertNil(normal.requestedNetwork)
        XCTAssertEqual(try TonConnectRequest.parse(link(network: "-3")).requestedNetwork, .testnet)
        XCTAssertEqual(try TonConnectRequest.parse(link(network: "-239")).requestedNetwork, .mainnet)
        XCTAssertThrowsError(try TonConnectRequest.parse(link(network: "-999")))
        XCTAssertThrowsError(try TonConnectRequest.parse(link(manifest: "https://user@shop.example")))
        XCTAssertThrowsError(try TonConnectRequest.parse(link(manifest: "http://shop.example")))
    }

    func testReturnLinksNameTheSessionAndNothingElse() throws {
        // TONSWAP opens this after it sends a transaction request over the bridge.
        for base in ["fearless-tc://", "tc://", "fearless://ton-connect", "https://fearlesswallet.io/ton-connect/mac/"] {
            XCTAssertEqual(TonConnectRequest.returningSession(base + "?id=\(peerID)&ret=back"), peerID)
        }
        XCTAssertEqual(TonConnectRequest.returningSession("fearless-tc://?trace_id=x&id=\(peerID.uppercased())"), peerID)
        let pairing = try link("fearless-tc://")
        for input in [pairing, pairing + "&ret=back", "fearless-tc://", "fearless-tc://?ret=back", "fearless-tc://?id=ab&ret=back",
                      "fearless-tc://?id=\(peerID)&id=\(peerID)", "fearless-tc://?id=\(peerID)&v=2",
                      "https://test.tonswap.org/?id=\(peerID)", "fearless-tc://evil.example?id=\(peerID)"] {
            XCTAssertNil(TonConnectRequest.returningSession(input), input)
        }
    }

    func testManifestBindsProofToHTTPSOriginAndWireResponseAdvertisesAccountAccess() throws {
        let request = try TonConnectRequest.parse(link(proof: "nonce"))
        let data = Data(#"{"name":"Shop","url":"https://shop.example/app"}"#.utf8)
        let proposal = try TonConnectProposal(request: request, data: data, generation: UUID())
        XCTAssertEqual(proposal.site, "shop.example")
        XCTAssertEqual(proposal.domain, "shop.example")
        let proof = TonConnectProof(timestamp: 1740000000, signature: Data(repeating: 1, count: 64).base64EncodedString())
        let message = try TonConnectTransport.connectEvent(proposal, address: testAddress, publicKey: peerID,
                                                            stateInit: "AQ==", network: .mainnet, proof: proof)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: message) as? [String: Any])
        let payload = try XCTUnwrap(json["payload"] as? [String: Any])
        let device = try XCTUnwrap(payload["device"] as? [String: Any])
        XCTAssertEqual(device["platform"] as? String, "mac")
        XCTAssertEqual(device["appName"] as? String, "fearless-macos")
        let features = try XCTUnwrap(device["features"] as? [Any])
        XCTAssertEqual(features.compactMap { $0 as? String }, ["SendTransaction"])
        let descriptors = features.compactMap { $0 as? [String: Any] }
        XCTAssertEqual(descriptors.count, 1)
        let descriptor = try XCTUnwrap(descriptors.first)
        XCTAssertEqual(descriptor["name"] as? String, "SendTransaction")
        XCTAssertEqual(descriptor["maxMessages"] as? Int, 1)
        XCTAssertEqual(descriptor["extraCurrencySupported"] as? Bool, false)
        let items = try XCTUnwrap(payload["items"] as? [[String: Any]])
        XCTAssertEqual(items.first?["address"] as? String, testAddress)
        XCTAssertEqual(items.first?["network"] as? String, "-239")
        let item = try XCTUnwrap(items.last?["proof"] as? [String: Any])
        XCTAssertEqual(item["payload"] as? String, "nonce")
        XCTAssertEqual((item["domain"] as? [String: Any])?["lengthBytes"] as? Int, 12)
        XCTAssertEqual(item["timestamp"] as? UInt64, proof.timestamp)
        let spoof = Data(#"{"name":"Spoof","url":"https://other.example"}"#.utf8)
        XCTAssertThrowsError(try TonConnectProposal(request: request, data: spoof, generation: UUID()))
        XCTAssertThrowsError(try TonConnectTransport.connectEvent(proposal, address: testAddress, publicKey: peerID,
                                                                  stateInit: "AQ==", network: .mainnet, proof: nil))
    }

    func testReadsEncryptedOfficialSDKFixtureAndRejectsTampering() throws {
        // Public fixture with disposable session keys, generated by @tonconnect/protocol 3.0.0 SessionCrypto.encrypt.
        let keys = #"{"peer":"jPXrYNaphrwIHfBgrA38X+1/zsem4QZ7nipDr+1zOHE=","publicKey":"mF0JWaJsyVe2blIfIAZU1JK6KR88pmDT1IUBQi3iCno=","secretKey":"CnCZdmNeT9YF7wF08X02QjHbclvSV4jzhspUS//NQBQ="}"#
        let channel = try JSONDecoder().decode(TonChannel.self, from: Data(keys.utf8))
        try channel.validate()
        let ciphertext = "Yq50UDI3+8HDZBExEn6lcSl6JdwyyUn6Lizya+lO3ZwwMj12Q259BziJSM/BF2ZShWAnlpgItJ+lOdOpBYVCOpS0nKO9QGrC62B3rvlGc9RBmk8r"
        func open(_ sender: String, _ message: String) throws -> Data? {
            channel.open(try JSONSerialization.data(withJSONObject: ["from": sender, "message": message]))
        }
        XCTAssertEqual(try open(peerID, ciphertext), Data(#"{"id":"0","method":"disconnect","params":[]}"#.utf8))
        XCTAssertNil(try open(peerID, "A" + ciphertext.dropFirst()))
        XCTAssertNil(try open(channel.publicKey.tonHex, ciphertext))
    }

    func testWalletResponseUsesFreshNonceAndAuthenticatesAsWallet() throws {
        let peer = try NaclBox.keyPair()
        let channel = try TonChannel(clientID: peer.publicKey.tonHex)
        let message = Data(#"{"event":"connect","id":0}"#.utf8)
        let bytes = try channel.box(message)
        XCTAssertNotEqual(try channel.box(message), bytes)
        XCTAssertEqual(try NaclBox.open(message: Data(bytes.dropFirst(24)), nonce: Data(bytes.prefix(24)),
                                        publicKey: channel.publicKey, secretKey: peer.secretKey), message)
    }

    func testSSESkipsKeepalivesAndBoundsMessageSize() throws {
        var parser = TonEventParser()
        let stream = ":keepalive\r\n\r\nevent: heartbeat\ndata: ping\n\nid: 17\nevent: message\ndata: first\ndata: second\n\n"
        let events = try stream.utf8.compactMap { try parser.append($0) }
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.id, "17")
        XCTAssertEqual(events.first?.data, Data("first\nsecond".utf8))
        XCTAssertThrowsError(try (0...100_000).forEach { _ in _ = try parser.append(65) })
    }
}
