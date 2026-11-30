import FearlessWalletConnect
import Foundation
import WalletCore
import XCTest
@testable import TonConnect

private actor TestBridge: TonBridge {
    struct Post { let data: Data; let topic: String }
    var posts: [Post] = []
    var cursor: String?
    private var receive: (@Sendable (Data, String?) async throws -> Void)?
    var waitForConnect = false
    var failDisconnect = false

    func suspendConnect() { waitForConnect = true }
    func resumeConnect() { waitForConnect = false }
    func setOffline() { failDisconnect = true }

    func manifest(at _: URL) async throws -> Data {
        Data(#"{"url":"https://shop.example/app","name":"Shop"}"#.utf8)
    }

    func send(_ data: Data, channel _: TonChannel, topic: String, traceID _: UUID?) async throws {
        if topic == "disconnect" && failDisconnect { throw TonConnectError.transport }
        posts.append(Post(data: data, topic: topic))
        if topic == "connect" {
            while waitForConnect {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    func listen(channel _: TonChannel, after cursor: String?,
                receive: @escaping @Sendable (Data, String?) async throws -> Void) async throws {
        self.cursor = cursor
        self.receive = receive
        try await Task.sleep(for: .seconds(60))
    }

    func invoke(_ method: String, id: String, cursor: String) async throws {
        for _ in 0..<100 where receive == nil { try await Task.sleep(for: .milliseconds(10)) }
        let callback = try XCTUnwrap(receive)
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": []])
        try await callback(data, cursor)
    }

    func reply(_ topic: String) async throws -> Data {
        for _ in 0..<100 where !posts.contains(where: { $0.topic == topic }) { try await Task.sleep(for: .milliseconds(10)) }
        return try XCTUnwrap(posts.last { $0.topic == topic }?.data)
    }
}

@MainActor
final class TonConnectTransportTests: XCTestCase {
    func testUserApprovalPersistsSessionAndDisconnectFromDAppRemovesIt() async throws {
        let store = InMemoryWalletConnectStore()
        let bridge = TestBridge()
        let wallet = WalletID()
        let transport = TonConnectTransport(bridge: bridge, store: store)
        try transport.start()
        let proposal = try await transport.prepare(TonConnectRequest.parse(link()))
        XCTAssertTrue(transport.sessions.isEmpty)
        try await transport.approve(proposal, walletID: wallet, address: testAddress, publicKey: peerID, stateInit: "AQ==")
        XCTAssertEqual(transport.sessions.first?.walletID, wallet)
        try await bridge.invoke("sendTransaction", id: "0", cursor: "10")
        let wire = try await bridge.reply("sendTransaction")
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
        XCTAssertEqual(reply["id"] as? String, "0")
        XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, 400)
        try await bridge.invoke("disconnect", id: "0", cursor: "11")
        XCTAssertEqual(transport.sessions.count, 1, "A repeated request id cannot revoke the grant")
        transport.stop()
        XCTAssertTrue(transport.sessions.isEmpty)
        let restoredBridge = TestBridge()
        let restored = TonConnectTransport(bridge: restoredBridge, store: store)
        try restored.start()
        XCTAssertEqual(restored.sessions.map(\.site), ["shop.example"])
        try await restoredBridge.invoke("disconnect", id: "1", cursor: "12")
        let cursor = await restoredBridge.cursor
        XCTAssertEqual(cursor, "10")
        let disconnect = try await restoredBridge.reply("disconnect")
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: disconnect) as? [String: Any])
        XCTAssertEqual(result["id"] as? String, "1")
        XCTAssertEqual((result["result"] as? [String: Any])?.count, 0)
        XCTAssertTrue(restored.sessions.isEmpty)
        restored.stop()
        try restored.start()
        XCTAssertTrue(restored.sessions.isEmpty)
    }

    func testSelectedOrRequestedTestnetIsSentAndRestored() async throws {
        for requested in [nil, "-3"] {
            let bridge = TestBridge()
            let store = InMemoryWalletConnectStore()
            let transport = TonConnectTransport(bridge: bridge, store: store)
            try transport.start()
            let proposal = try await transport.prepare(TonConnectRequest.parse(link(network: requested)))
            if requested != nil {
                do {
                    try await transport.approve(proposal, walletID: WalletID(), address: testAddress, publicKey: peerID,
                                                stateInit: "AQ==", network: .mainnet)
                    XCTFail("A network fixed by the website must match its response.")
                } catch TonConnectError.unsupportedNetwork {}
                XCTAssertTrue(transport.sessions.isEmpty)
            }
            let wallet = WalletID()
            try await transport.approve(proposal, walletID: wallet, address: testAddress, publicKey: peerID,
                                        stateInit: "AQ==", network: requested == nil ? .testnet : nil)
            let event = try await bridge.reply("connect")
            let message = try XCTUnwrap(JSONSerialization.jsonObject(with: event) as? [String: Any])
            let payload = try XCTUnwrap(message["payload"] as? [String: Any])
            let items = try XCTUnwrap(payload["items"] as? [[String: String]])
            XCTAssertEqual(items.first?["network"], "-3")
            XCTAssertEqual(items.first?["address"], testAddress)
            XCTAssertEqual((payload["device"] as? [String: Any])?["appName"] as? String, "fearless")
            transport.stop()
            let restored = TonConnectTransport(bridge: TestBridge(), store: store)
            try restored.start()
            XCTAssertEqual(restored.sessions.first?.network, .testnet)
            XCTAssertEqual(restored.sessions.first?.walletID, wallet)
            restored.stop()
        }
    }

    func testLegacySessionWithoutNetworkRestoresAsMainnet() async throws {
        let store = InMemoryWalletConnectStore()
        let transport = TonConnectTransport(bridge: TestBridge(), store: store)
        try transport.start()
        let proposal = try await transport.prepare(TonConnectRequest.parse(link()))
        let wallet = WalletID()
        try await transport.approve(proposal, walletID: wallet, address: testAddress, publicKey: peerID, stateInit: "AQ==")
        XCTAssertEqual(transport.sessions.first?.network, .mainnet)
        transport.stop()
        let bytes = try XCTUnwrap(store.loadSecrets())
        var records = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [[String: Any]])
        var grant = try XCTUnwrap(records[0]["grant"] as? [String: Any])
        grant.removeValue(forKey: "network")
        records[0]["grant"] = grant
        try store.saveSecrets(JSONSerialization.data(withJSONObject: records))
        try transport.start()
        let session = try XCTUnwrap(transport.sessions.first)
        XCTAssertEqual(session.walletID, wallet)
        XCTAssertEqual(session.address, testAddress)
        XCTAssertEqual(session.network, .mainnet)
        transport.stop()
    }

    func testRejectAndManifestErrorsAreReportedToThePeer() async throws {
        let bridge = TestBridge()
        let transport = TonConnectTransport(bridge: bridge, store: InMemoryWalletConnectStore())
        try transport.start()
        let proposal = try await transport.prepare(TonConnectRequest.parse(link()))
        try await transport.reject(proposal)
        func code() async throws -> Int? {
            let data = try await bridge.reply("connect_error")
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["payload"]
                .flatMap { ($0 as? [String: Any])?["code"] as? Int }
        }
        let declined = try await code()
        XCTAssertEqual(declined, 300)
        do {
            _ = try await transport.prepare(TonConnectRequest.parse(link(proof: "nonce", manifest: "https://another.example/file")))
            XCTFail("Refuse a login proof for a different origin")
        } catch TonConnectError.invalidManifest { }
        let invalid = try await code()
        XCTAssertEqual(invalid, 3)
        XCTAssertTrue(transport.sessions.isEmpty)
    }

    func testLockCancelsAnApprovalAndStaleProposalCannotSurviveUnlock() async throws {
        let store = InMemoryWalletConnectStore()
        let bridge = TestBridge()
        let transport = TonConnectTransport(bridge: bridge, store: store)
        try transport.start()
        let proposal = try await transport.prepare(TonConnectRequest.parse(link()))
        await bridge.suspendConnect()
        let approval = Task {
            try await transport.approve(proposal, walletID: WalletID(), address: testAddress, publicKey: peerID, stateInit: "AQ==")
        }
        _ = try await bridge.reply("connect")
        transport.stop()
        await bridge.resumeConnect()
        do { try await approval.value; XCTFail("A locked approval must fail") } catch {}
        try transport.start()
        XCTAssertTrue(transport.sessions.isEmpty)
        do {
            try await transport.approve(proposal, walletID: WalletID(), address: testAddress, publicKey: peerID, stateInit: "AQ==")
            XCTFail("A proposal from the previous unlock must fail")
        } catch TonConnectError.locked { }
    }

    func testOfflineRemovalAndVaultResetRevokeLocally() async throws {
        let store = InMemoryWalletConnectStore()
        let bridge = TestBridge()
        let transport = TonConnectTransport(bridge: bridge, store: store)
        try transport.start()
        func connect() async throws {
            let proposal = try await transport.prepare(TonConnectRequest.parse(link()))
            try await transport.approve(proposal, walletID: WalletID(), address: testAddress, publicKey: peerID, stateInit: "AQ==")
        }
        try await connect()
        await bridge.setOffline()
        do { try await transport.disconnect(peerID); XCTFail("The offline peer could not be notified") }
        catch TonConnectError.transport {}
        XCTAssertTrue(transport.sessions.isEmpty)
        try await connect()
        try transport.removeSessions(except: [])
        transport.stop()
        try transport.start()
        XCTAssertTrue(transport.sessions.isEmpty)
        try await connect()
        try transport.forgetAll()
        try transport.start()
        XCTAssertTrue(transport.sessions.isEmpty)
    }
}
