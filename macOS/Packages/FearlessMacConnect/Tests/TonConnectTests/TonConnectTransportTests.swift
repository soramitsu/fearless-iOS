import FearlessWalletConnect
import Foundation
import WalletCore
import XCTest
@testable import TonConnect

private actor TestBridge: TonBridge {
    struct Post { let data: Data; let topic: String }
    var posts: [Post] = []
    var manifestRequests: [URL] = []
    var cursor: String?
    private var receive: (@Sendable (Data, String?) async throws -> Void)?
    var waitForConnect = false
    var failDisconnect = false

    func suspendConnect() { waitForConnect = true }
    func resumeConnect() { waitForConnect = false }
    func setOffline() { failDisconnect = true }

    func manifest(at url: URL) async throws -> Data {
        manifestRequests.append(url)
        return Data(#"{"url":"https://shop.example/app","name":"Shop"}"#.utf8)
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

    func invoke(_ method: String, id: String, cursor: String, params: [String] = []) async throws {
        for _ in 0..<100 where receive == nil { try await Task.sleep(for: .milliseconds(10)) }
        let callback = try XCTUnwrap(receive)
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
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
        XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, 1)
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

    func testTransactionRequiresReviewAndReplaysOnlyTheSavedResult() async throws {
        let bridge = TestBridge(), store = InMemoryWalletConnectStore()
        let transport = TonConnectTransport(bridge: bridge, store: store)
        var reviews = 0
        transport.onTransactionChanged = { if $0 != nil { reviews += 1 } }
        try transport.start()
        let proposal = try await transport.prepare(TonConnectRequest.parse(link()))
        try await transport.approve(proposal, walletID: WalletID(), address: testAddress, publicKey: peerID, stateInit: "AQ==")
        let rpc = ["transaction parameters"]
        try await bridge.invoke("sendTransaction", id: "1", cursor: "10", params: rpc)
        let first = try XCTUnwrap(transport.transaction)
        XCTAssertEqual(first.parameters, rpc.first)
        try await bridge.invoke("sendTransaction", id: "1", cursor: "10", params: rpc)
        XCTAssertEqual(reviews, 1)
        let before = await bridge.posts
        XCTAssertEqual(before.map(\.topic), ["connect"])
        try await transport.finish(first, outcome: .declined)
        let decline = try await bridge.reply("sendTransaction")
        let declineJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: decline) as? [String: Any])
        XCTAssertEqual((declineJSON["error"] as? [String: Any])?["code"] as? Int, 300)
        try await bridge.invoke("sendTransaction", id: "2", cursor: "12", params: rpc)
        try await transport.finish(XCTUnwrap(transport.transaction), outcome: .sent(boc: "AQ=="))
        let sent = try await bridge.reply("sendTransaction")
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [String: String])
        XCTAssertEqual(result, ["id": "2", "result": "AQ=="])
        transport.stop()
        let otherBridge = TestBridge()
        let reopened = TonConnectTransport(bridge: otherBridge, store: store)
        reopened.onTransactionChanged = { if $0 != nil { XCTFail("Replayed a spend approval") } }
        try reopened.start()
        try await otherBridge.invoke("sendTransaction", id: "2", cursor: "13", params: rpc)
        let replay = try await otherBridge.reply("sendTransaction")
        XCTAssertEqual(replay, sent)
        XCTAssertNil(reopened.transaction)
        reopened.stop()
    }

    func testLockDuringReviewNeverRevivesApprovalAndDisconnectCancelsIt() async throws {
        let bridge = TestBridge(), store = InMemoryWalletConnectStore()
        let transport = TonConnectTransport(bridge: bridge, store: store)
        transport.onTransactionChanged = { _ in }
        try transport.start()
        let proposal = try await transport.prepare(TonConnectRequest.parse(link()))
        try await transport.approve(proposal, walletID: WalletID(), address: testAddress, publicKey: peerID, stateInit: "AQ==")
        try await bridge.invoke("sendTransaction", id: "0", cursor: "1", params: ["tx"])
        let stale = try XCTUnwrap(transport.transaction)
        transport.stop()
        XCTAssertNil(transport.transaction)
        let otherBridge = TestBridge()
        let reopened = TonConnectTransport(bridge: otherBridge, store: store)
        reopened.onTransactionChanged = { _ in }
        try reopened.start()
        let bytes = try await otherBridge.reply("sendTransaction")
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, 0)
        do { try await reopened.finish(stale, outcome: .sent(boc: "AQ==")); XCTFail("Used stale review") }
        catch TonConnectError.unavailableSession {}
        try await otherBridge.invoke("sendTransaction", id: "1", cursor: "2", params: ["tx"])
        XCTAssertNotNil(reopened.transaction)
        try await otherBridge.invoke("disconnect", id: "2", cursor: "3")
        XCTAssertNil(reopened.transaction)
        XCTAssertTrue(reopened.sessions.isEmpty)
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
            XCTAssertEqual((payload["device"] as? [String: Any])?["appName"] as? String, "fearless-macos")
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

    func testOldTonSwapMainnetGrantCanDisconnectButCannotRequestPayment() async throws {
        let store = InMemoryWalletConnectStore()
        let grant = TonConnectSession(id: peerID, site: "test.tonswap.org", walletID: WalletID(),
                                      address: testAddress, network: .mainnet)
        let record = try TonConnectTransport.Record(grant: grant, channel: TonChannel(clientID: peerID))
        try store.saveSecrets(JSONEncoder().encode([record]))
        let bridge = TestBridge()
        let transport = TonConnectTransport(bridge: bridge, store: store)
        transport.onTransactionChanged = { if $0 != nil { XCTFail("Unexpected mainnet review") } }
        try transport.start()
        defer { transport.stop() }
        try await bridge.invoke("sendTransaction", id: "1", cursor: "1", params: ["tx"])
        let wire = try await bridge.reply("sendTransaction")
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
        XCTAssertNotNil(reply["error"])
        XCTAssertNil(transport.transaction)
        try await bridge.invoke("disconnect", id: "2", cursor: "2")
        XCTAssertTrue(transport.sessions.isEmpty)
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
        let invalidReply = try await bridge.reply("connect_error")
        let invalidPayload = (try JSONSerialization.jsonObject(with: invalidReply) as? [String: Any])?["payload"] as? [String: Any]
        XCTAssertEqual(invalidPayload?["message"] as? String, "App manifest content error")
        let before = await bridge.manifestRequests
        do {
            _ = try await transport.prepare(TonConnectRequest.parse(link(manifest: "https://missing/manifest.json")))
            XCTFail("A single-label manifest host must never be fetched")
        } catch TonConnectError.unavailableManifest { }
        let after = await bridge.manifestRequests
        XCTAssertEqual(before, after)
        let missingReply = try await bridge.reply("connect_error")
        let missingPayload = (try JSONSerialization.jsonObject(with: missingReply) as? [String: Any])?["payload"] as? [String: Any]
        XCTAssertEqual(missingPayload?["code"] as? Int, 2)
        XCTAssertEqual(missingPayload?["message"] as? String, "App manifest not found")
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
