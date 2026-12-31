import CryptoKit
import Foundation
import WalletCore
import XCTest
@testable import IrohaConnect

private struct BrowserFixture: Decodable {
    let walletURI: String
    let accountID: String
    let open, approved, preimage, signature, publicKey, sign, denied, close: Data

    static func load(_ name: String = "browser") throws -> Self {
        let file = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }

    func startSession() throws -> IrohaPairingSession {
        try IrohaPairingSession(IrohaPairingInput.handoff(walletURI), entropy: Data(repeating: 0x55, count: 32))
    }

    var proof: IrohaConnectionProof {
        IrohaConnectionProof(accountID: accountID, publicKey: publicKey, signature: signature)
    }
}

final class IrohaRelayTests: XCTestCase {
    func testBrowserExchangeAndNarrowedPermissions() throws {
        // Browser SDK fixture: a site asks for raw/transaction signing, receives the verified
        // account-only approval, then receives an encrypted UNAUTHORIZED for its transaction.
        for network in IrohaConnectNetwork.allCases {
            let fixture = try BrowserFixture.load(network == .taira ? "browser" : "minamoto")
            let session = try fixture.startSession()
            XCTAssertEqual(session.network, network)
            XCTAssertEqual(session.handoff.nodeURL.absoluteString, network.rawValue)
            XCTAssertEqual(session.handoff.webSocketURL.scheme, "wss")
            XCTAssertEqual(session.handoff.webSocketURL.host, session.handoff.nodeURL.host)
            XCTAssertEqual(session.handoff.webSocketURL.path, "/v1/connect/ws")
            guard case let .review(site) = try session.receive(fixture.open) else { return XCTFail("Expected website review") }
            XCTAssertEqual(site, "demo.example")
            let challenge = try session.challenge()
            XCTAssertEqual(challenge.network, network)
            XCTAssertEqual(try challenge.preimage(accountID: fixture.accountID, publicKey: fixture.publicKey), fixture.preimage)
            XCTAssertEqual(try session.approve(fixture.proof), fixture.approved)
            guard case let .refused(denied, _) = try session.receive(fixture.sign) else { return XCTFail("Expected signing request denial") }
            XCTAssertEqual(denied, fixture.denied)
            guard case .closed = try session.receive(fixture.close) else { return XCTFail("Expected authenticated close") }
        }
    }

    func testRequestedTransactionGrantChangesSignedProofOnBothNetworks() throws {
        let test = try BrowserFixture.load()
        let session = try test.startSession()
        _ = try session.receive(test.open)
        XCTAssertTrue(session.transactionPermissionRequested)
        let preimage = try session.challenge(allowTransactions: true).preimage(accountID: test.accountID, publicKey: test.publicKey)
        XCTAssertNotEqual(preimage, test.preimage)
        XCTAssertThrowsError(try session.approve(test.proof))
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: 0x77, count: 32))
        let grant = try IrohaConnectionProof(accountID: test.accountID, publicKey: test.publicKey, signature: key.signature(for: preimage))
        XCTAssertNotEqual(try session.approve(grant), test.approved)
        guard case let .refused(response, _) = try session.receive(test.sign) else { return XCTFail("Opaque transaction reached review") }
        XCTAssertNotEqual(response, test.denied)
        XCTAssertThrowsError(try session.declineTransaction())

        let main = try BrowserFixture.load("minamoto")
        let mainSession = try main.startSession()
        _ = try mainSession.receive(main.open)
        XCTAssertTrue(mainSession.transactionPermissionRequested)
        _ = try mainSession.challenge(allowTransactions: true)
        XCTAssertThrowsError(try mainSession.approve(main.proof))
    }

    func testSessionRequiresBoundOpenAndOneApproval() throws {
        let fixture = try BrowserFixture.load()
        let session = try fixture.startSession()
        XCTAssertNil(try session.goodbye())
        XCTAssertThrowsError(try session.approve(fixture.proof))
        var malformed = fixture.open
        malformed[8] = 2 // Each byte of the relay's fixed-size SID has an exact one-byte field.
        XCTAssertThrowsError(try session.receive(malformed))
        _ = try session.receive(fixture.open)
        XCTAssertNotNil(try session.goodbye())
        XCTAssertThrowsError(try session.receive(fixture.open))
        let badProof = IrohaConnectionProof(accountID: fixture.accountID, publicKey: fixture.publicKey, signature: Data(repeating: 0, count: 64))
        XCTAssertThrowsError(try session.approve(badProof))
        _ = try session.approve(fixture.proof)
        XCTAssertThrowsError(try session.approve(fixture.proof))
        XCTAssertNotNil(try session.goodbye())
        var tampered = fixture.sign
        tampered[tampered.count - 1] ^= 1
        XCTAssertThrowsError(try session.receive(tampered))
    }

    /// What a node reports about itself, and its first block.
    private func node(_ network: IrohaConnectNetwork, genesis: String? = nil, prefix: Int? = nil,
                      dataModel: Any? = nil) throws -> (capabilities: Data, genesis: Data, node: Data) {
        let literal = genesis ?? network.genesis
        return try (
            JSONSerialization.data(withJSONObject: ["network_id": literal, "network_prefix": prefix ?? network.addressPrefix]),
            JSONSerialization.data(withJSONObject: ["hash": literal, "height": 1, "prev_block_hash": NSNull()] as [String: Any]),
            JSONSerialization.data(withJSONObject: ["data_model_version": dataModel ?? network.dataModelVersion])
        )
    }

    func testDiscoveryNeedsThePinnedGenesisPrefixAndDataModel() throws {
        for deployment in IrohaConnectNetwork.allCases {
            let network = try IrohaConnectNetworkID.parse(deployment.genesis)
            func check(_ answers: (capabilities: Data, genesis: Data, node: Data), network: IrohaConnectNetworkID = network) throws {
                try IrohaNetworkDiscovery.validate(deployment: deployment, network: network, capabilities: answers.capabilities,
                                                   genesis: answers.genesis, node: answers.node)
            }
            let answers = try node(deployment)
            XCTAssertNoThrow(try check(answers))
            // The ledger that a reset of Taira founded on 22 December 2026, reported by the node and asked for by the link.
            let other = "hash:2536F59628AD89451C8B54A43AD37D59C7A002381D38041A682624624FFAEE5B#21F5"
            XCTAssertThrowsError(try check(node(deployment, genesis: other)))
            XCTAssertThrowsError(try check(node(deployment, genesis: other), network: IrohaConnectNetworkID.parse(other)))
            XCTAssertThrowsError(try check(node(deployment, prefix: deployment == .taira ? 753 : 369)))
            for version: Any in [deployment.dataModelVersion == 4 ? 5 : 4, 6, "\(deployment.dataModelVersion)", NSNull()] {
                XCTAssertThrowsError(try check(node(deployment, dataModel: version)))
            }
            XCTAssertThrowsError(try check((answers.capabilities, answers.genesis, Data("{}".utf8))))
            for invalid: [String: Any] in [["hash": deployment.genesis, "height": 1],
                                           ["hash": deployment.genesis, "height": 2, "prev_block_hash": NSNull()]] {
                XCTAssertThrowsError(try check((answers.capabilities, JSONSerialization.data(withJSONObject: invalid), answers.node)))
            }
        }
    }

    /// `fixtures/connect` of hyperledger-iroha: the protocol of data model 5, with an ML-DSA account.
    func testReproducesThePublishedVectorsOfDataModelFive() throws {
        func vector(_ name: String) throws -> [String: Any] {
            var folder = URL(fileURLWithPath: #filePath)
            for _ in 0..<6 { folder.deleteLastPathComponent() }
            let file = folder.appendingPathComponent("fearlessTests/Fixtures/Iroha/\(name).json")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        }
        let session = try vector("session_vectors"), frames = try vector("relay_frames_v1")
        let approval = try XCTUnwrap(session["approval"] as? [String: Any]), open = try XCTUnwrap(frames["open"] as? [String: Any])
        let tokens = try XCTUnwrap(session["tokens"] as? [String: Any])
        func hex(_ value: Any?) throws -> Data {
            let digits = try Array(XCTUnwrap(value as? String))
            return try Data(stride(from: 0, to: digits.count, by: 2).map { try XCTUnwrap(UInt8(String(digits[$0...$0 + 1]), radix: 16)) })
        }
        let appKey = try hex(session["app_pk_hex"]), identifier = try hex(session["sid_hex"])
        let sealed = try IrohaMLKEM768.encapsulate(to: appKey, entropy: hex(session["wallet_encapsulation_coins_hex"]))
        XCTAssertEqual(sealed.ciphertext, try hex(approval["wallet_ct_hex"]))
        XCTAssertEqual(sealed.sharedSecret.withUnsafeBytes { Data($0) }, try hex(session["shared_secret_hex"]))

        // The frames need a network on data model 5. No ledger that this wallet pins has moved there yet.
        XCTAssertFalse(IrohaConnectNetwork.minamoto.acceptsAppKey(appKey))
        guard IrohaConnectNetwork.taira.dataModelVersion == 5 else {
            XCTAssertFalse(IrohaConnectNetwork.taira.acceptsAppKey(appKey))
            throw XCTSkip("Taira is on data model \(IrohaConnectNetwork.taira.dataModelVersion)")
        }
        XCTAssertTrue(IrohaConnectNetwork.taira.acceptsAppKey(appKey))
        guard case let .open(request) = try IrohaConnectWireCodec.relayMessage(hex(open["hex"]), sessionID: identifier, network: .taira).message
        else { return XCTFail("Expected the website's opening") }
        XCTAssertEqual(request.appPublicKey, appKey)
        XCTAssertThrowsError(try IrohaConnectWireCodec.relayMessage(hex(open["hex"]), sessionID: identifier, network: .minamoto))

        // The approval up to the account, whose ML-DSA key this wallet cannot hold, and its last field.
        let relay = try Data("iroha-connect|relay-auth|v1".utf8) + identifier + Data(XCTUnwrap(tokens["relay"] as? String).utf8)
        let relayHash = Data(SHA256.hash(data: relay))
        XCTAssertEqual(relayHash, try hex(session["relay_auth_hash_hex"]))
        let networkID = try hex(session["network_id_hex"])
        let fixture = try BrowserFixture.load()
        let challenge = try IrohaConnectionChallenge(
            network: .taira, networkID: networkID, constraintsHash: hex(approval["constraints_hash_hex"]), sessionID: identifier,
            appPublicKey: appKey, walletShare: sealed.ciphertext, permissionsHash: relayHash, relayHash: relayHash
        )
        let ours = try challenge.preimage(accountID: fixture.accountID, publicKey: fixture.publicKey)
        let theirs = try hex(approval["approve_preimage_hex"])
        let account = try XCTUnwrap(theirs.range(of: Data("account_id".utf8))).lowerBound
        XCTAssertEqual(ours.prefix(account), theirs.prefix(account))
        XCTAssertEqual(ours.suffix(52), theirs.suffix(52))
    }

    /// The code for systems before iOS 26 and macOS 26 against Apple's: CryptoKit opens what it seals.
    func testCryptoKitOpensWhatTheCodeForEarlierSystemsSeals() throws {
        guard #available(macOS 26, *) else { throw XCTSkip("CryptoKit has no ML-KEM here") }
        for _ in 0 ..< 50 {
            let app = try MLKEM768.PrivateKey()
            let entropy = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            let sealed = try IrohaMLKEM768.encapsulate(to: app.publicKey.rawRepresentation, entropy: entropy)
            XCTAssertEqual(try app.decapsulate(sealed.ciphertext), sealed.sharedSecret)
        }
    }

    func testMainnetRejectsCrossNetworkAndAlternateOrigins() throws {
        let main = try BrowserFixture.load("minamoto")
        let test = try BrowserFixture.load()
        let session = try main.startSession()
        XCTAssertThrowsError(try session.receive(test.open))
        _ = try session.receive(main.open)
        XCTAssertThrowsError(try session.approve(test.proof))
        XCTAssertEqual(session.handoff.networkID.literal, IrohaConnectNetwork.minamoto.genesis)
        // A link that names one network's node and the other's ledger.
        for (link, other) in [(main, IrohaConnectNetwork.taira), (test, .minamoto)] {
            XCTAssertThrowsError(try IrohaPairingInput.link(link.walletURI.replacingOccurrences(
                of: try XCTUnwrap(URL(string: (other == .taira ? IrohaConnectNetwork.minamoto : .taira).rawValue)?.host),
                with: try XCTUnwrap(URL(string: other.rawValue)?.host))))
        }
        for suffix in ["minamoto.sora.org.example", "minamoto.sora.org%3A443", "minamoto.sora.org%2F",
                       "minamoto.sora.org%40taira.sora.org", "minamoto%252Esora.org"] {
            let input = main.walletURI.replacingOccurrences(of: "minamoto.sora.org", with: suffix)
            XCTAssertThrowsError(try IrohaPairingInput.link(input))
        }
        for prefix in ["https://connect", "fearless://%63onnect", "iroha://connect:", "iroha://fake@connect"] {
            XCTAssertThrowsError(try IrohaPairingInput.link(main.walletURI.replacingOccurrences(of: "irohaconnect://connect", with: prefix)))
        }
    }

    func testPairingLinksRejectOtherRolesNetworksAndRelays() throws {
        let uri = try BrowserFixture.load().walletURI
        XCTAssertEqual(try IrohaPairingInput.link(" \n" + uri + "\n"), uri)
        for scheme in ["iroha://", "fearless://"] {
            let alternate = uri.replacingOccurrences(of: "irohaconnect://", with: scheme)
            XCTAssertEqual(try IrohaPairingInput.link(alternate), alternate)
        }
        XCTAssertThrowsError(try IrohaPairingInput.link(uri.replacingOccurrences(of: "irohaconnect://connect", with: "fearless://wc")))
        for value in [uri + "&sid=x", uri + "#token", uri.replacingOccurrences(of: "role=wallet", with: "role=app"),
                      uri.replacingOccurrences(of: "taira.sora.org", with: "example.com"),
                      uri.replacingOccurrences(of: "4978D0BD", with: "4978D0BE"),
                      uri.replacingOccurrences(of: "sid=", with: "sid=x")] {
            XCTAssertThrowsError(try IrohaPairingInput.link(value))
        }
    }
}

@MainActor
private final class MockSocket: IrohaSocket {
    var received: Data?
    var sent: [Data] = []
    private var reader: CheckedContinuation<Data, Error>?

    func receive() async throws -> Data {
        if let data = received {
            received = nil
            return data
        }
        return try await withCheckedThrowingContinuation { reader = $0 }
    }

    func send(_ frame: Data) async throws { sent.append(frame) }

    func close() {
        reader?.resume(throwing: CancellationError())
        reader = nil
    }
}

private actor SuspendedSigner: IrohaConnectSigning {
    private var continuation: CheckedContinuation<Void, Never>?
    var waiting: Bool { continuation != nil }

    func approveConnection(walletID: WalletID, approval: UserApproval, challenge: IrohaConnectionChallenge) async throws -> IrohaConnectionProof {
        await withCheckedContinuation { continuation = $0 }
        let fixture = try BrowserFixture.load(challenge.network == .taira ? "browser" : "minamoto")
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: 0x77, count: 32))
        let signature = try key.signature(for: challenge.preimage(accountID: fixture.accountID, publicKey: fixture.publicKey))
        return IrohaConnectionProof(accountID: fixture.accountID, publicKey: fixture.publicKey, signature: signature)
    }

    func signTransaction(walletID: WalletID, approval: UserApproval, transaction: IrohaReviewedTransaction) async throws -> Data {
        throw IrohaTransactionReviewError.unsupported
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
final class IrohaConnectModelTests: XCTestCase {
    func testColdLaunchLockAndStaleApproval() async throws {
        let fixture = try BrowserFixture.load()
        let socket = MockSocket()
        socket.received = fixture.open
        let signer = SuspendedSigner()
        var starts = 0
        let model = IrohaConnectModel(signer: signer, verifyNetwork: { _, _ in }) { _ in starts += 1; return socket }
        await model.open(fixture.walletURI)
        await model.vaultChanged(.uninitialized)
        await model.vaultChanged(.locked)
        XCTAssertTrue(model.hasPendingLink)
        XCTAssertEqual(starts, 0)
        await model.vaultChanged(.unlocked)
        try await wait { model.phase == .review(site: "demo.example", network: .taira) }
        await model.open(fixture.walletURI)
        XCTAssertEqual(starts, 1)
        XCTAssertTrue(socket.sent.isEmpty)
        let wallet = WalletID()
        let approval = Task { await model.approve(walletID: wallet, approval: .password("test")) }
        try await wait { await signer.waiting }
        await model.vaultChanged(.locked)
        await signer.resume()
        await approval.value
        try await wait { !socket.sent.isEmpty }
        XCTAssertEqual(socket.sent, [IrohaConnectWireCodec.relayRejection(sessionID: try IrohaPairingInput.handoff(fixture.walletURI).sessionID, sequence: 1)])
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(model.hasPendingLink)
    }

    func testRemovedWalletEndsLiveMainnetConnectionAndPendingLinkCanBeCancelled() async throws {
        let fixture = try BrowserFixture.load("minamoto")
        let signer = SuspendedSigner()
        let socket = MockSocket()
        socket.received = fixture.open
        let model = IrohaConnectModel(signer: signer, verifyNetwork: { network, identity in
            XCTAssertEqual(network, .minamoto)
            XCTAssertEqual(identity.literal, "hash:92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3#FE85")
        }) { _ in socket }
        await model.open(fixture.walletURI)
        model.disconnect()
        XCTAssertFalse(model.hasPendingLink)
        await model.vaultChanged(.unlocked)
        XCTAssertEqual(model.phase, .idle)
        await model.open(fixture.walletURI)
        try await wait { model.phase == .review(site: "demo.example", network: .minamoto) }
        let wallet = WalletID()
        let approval = Task { await model.approve(walletID: wallet, approval: .password("test")) }
        try await wait { await signer.waiting }
        await signer.resume()
        await approval.value
        XCTAssertEqual(model.phase, .connected(site: "demo.example", account: fixture.accountID, network: .minamoto))
        XCTAssertEqual(socket.sent.count, 1)
        model.walletsChanged([wallet])
        XCTAssertEqual(model.phase, .connected(site: "demo.example", account: fixture.accountID, network: .minamoto))
        model.walletsChanged([])
        XCTAssertEqual(model.phase, .idle)
        try await wait { socket.sent.count == 2 }
    }

    func testMismatchNeverOpensAuthenticatedSocket() async throws {
        let fixture = try BrowserFixture.load()
        var starts = 0
        let model = IrohaConnectModel(signer: SuspendedSigner(), verifyNetwork: { _, _ in
            throw IrohaNetworkDiscovery.Failure.mismatch
        }) { _ in
            starts += 1
            return MockSocket()
        }
        await model.vaultChanged(.unlocked)
        await model.open(fixture.walletURI)
        try await wait { model.failure != nil }
        XCTAssertEqual(starts, 0)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(try XCTUnwrap(model.failure).contains("token="))
    }

    private func wait(for predicate: @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !(await predicate()) {
            guard ContinuousClock.now < deadline else { throw WaitTimedOut() }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private struct WaitTimedOut: Error {}
}
