import Foundation
import SSFCrypto
import SSFUtils
import WalletCore
import XCTest
@testable import WalletEngine

/// A Substrate transfer submitted and watched over a secure WebSocket node,
/// with the node played by a loopback server that answers from recorded
/// Polkadot Asset Hub storage and dispatch events.
final class CovM3SubstrateWatchTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("covm3-\(UUID().uuidString)")
    private let password = "Published-Test-Password2026"
    private let sampleSeed = String(repeating: "46", count: 32)
    private let recipient = "165GUHN1DS7cSeJWA6VPQNnVcKGuyBB7F48PaEb2bcSLnYur"
    private let head = "0x" + String(repeating: "01", count: 32)
    private let included = "0x" + String(repeating: "0b", count: 32)
    private var server: CovM3RPCServer?

    /// What the node does once the extrinsic is submitted.
    private enum Watch {
        case finalizeAt(index: Int)
        case statuses([Any])
        case silent
    }

    override func tearDownWithError() throws {
        server?.stop()
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private struct Setup {
        let store: EngineStore
        let network: NetworkServices
        let wallet: Wallet
        let chain: ChainID
        let server: CovM3RPCServer
        let watch: CovM3WatchScript
        let session: URLSession
    }

    /// The node's scripted behaviour, changed between transfers.
    final class CovM3WatchScript: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Any = 0
        private var nextNonce = 1
        var behaviour: Any {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }

        func takeNonce() -> Int {
            lock.withLock {
                defer { nextNonce += 1 }
                return nextNonce
            }
        }

        private var submittedHex: [String] = []
        func submitted(_ hex: String) { lock.withLock { submittedHex.append(hex) } }
        var lastSubmitted: String? { lock.withLock { submittedHex.last } }
    }

    private func setUpNode(deadline: TimeInterval = 120) async throws -> Setup {
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.file.contains("polkadot-asset-hub") })
        let chain = ChainID(snapshot.genesis)
        let storage = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "storage", withExtension: "json")))) as? [String: Any])
        let account = try XCTUnwrap((storage["system"] as? [String: String])?["value"])
        let recorded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "dispatch", withExtension: "json")))) as? [String: Any])
        let eventsKey = try XCTUnwrap(recorded["storageKey"] as? String)
        let events = try XCTUnwrap(recorded["storageValue"] as? String)
        let script = CovM3WatchScript()
        let head = self.head, included = self.included
        let server = try CovM3RPCServer(tls: true) { method, params, id in
            let reply = { (value: Any) in [CovM3RPCServer.result(id, value)] }
            switch method {
            case "chain_getBlockHash":
                let number = params.first as? Int ?? 0
                return reply(number == 0 ? "0x" + snapshot.genesis : String(format: "0x%064x", number))
            case "chain_getFinalizedHead": return reply(head)
            case "chain_getHeader": return reply(["number": "0x10"])
            case "state_getRuntimeVersion": return reply(["specVersion": snapshot.specVersion, "transactionVersion": snapshot.transactionVersion])
            case "state_getStorageHash": return reply(snapshot.codeHash)
            case "state_getStorage":
                return reply(params.first as? String == eventsKey ? events : account)
            case "system_accountNextIndex": return reply(script.takeNonce())
            case "payment_queryInfo": return reply(["partialFee": "100"])
            case "author_submitAndWatchExtrinsic":
                script.submitted(params.first as? String ?? "")
                var frames = [CovM3RPCServer.result(id, "watch-\(id)")]
                switch script.behaviour {
                case is Int:
                    frames.append(CovM3RPCServer.notification("watch-\(id)", "ready"))
                    frames.append(CovM3RPCServer.notification("watch-\(id)", ["inBlock": included]))
                    frames.append(CovM3RPCServer.notification("watch-\(id)", ["finalized": included]))
                case let statuses as [Any]:
                    frames += statuses.map { CovM3RPCServer.notification("watch-\(id)", $0) }
                default:
                    frames.append(CovM3RPCServer.notification("watch-\(id)", "ready"))
                }
                return frames
            case "author_unwatchExtrinsic": return reply(true)
            case "chain_getBlock":
                let position = script.behaviour as? Int ?? 0
                var calls = ["0x00", "0x01", "0x02"]
                calls[position] = script.lastSubmitted ?? "0x"
                return reply(["block": ["header": ["parentHash": head], "extrinsics": calls] as [String: Any]])
            default:
                return [CovM3RPCServer.error(id, message: "Unexpected \(method)")]
            }
        }
        self.server = server
        let url = try await server.start()
        let session = CovM3LoopbackTrust.session()
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: "covm3.\(UUID().uuidString)", urlSession: session))
        let network = NetworkServices(store: store, session: session, tracking: .init(
            evmDeadline: 1, substrateDeadline: deadline, firstDelay: 0.01, maximumDelay: 0.05
        ))
        let node = ChainNode(name: "Loopback", url: url, isCustom: true)
        try await store.editPreferences {
            $0.custom[chain.rawValue] = [node]
            $0.selected[chain.rawValue] = url
        }
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(
            name: "Fixture",
            source: .seed(hex: sampleSeed, ecosystem: .substrate, options: DerivationOptions(substrateCryptoType: .ed25519))
        )
        return Setup(store: store, network: network, wallet: wallet, chain: chain, server: server, watch: script, session: session)
    }

    private func transfer(_ setup: Setup, units: String = "100") throws -> TransferRequest {
        try TransferRequest(
            walletID: setup.wallet.id,
            assetID: .native(setup.chain),
            recipient: recipient,
            amount: XCTUnwrap(TokenAmount(units: units, decimals: 10))
        )
    }

    /// Reviews and submits a transfer and collects every progress stage.
    private func send(
        _ setup: Setup,
        _ behaviour: Any,
        units: String = "100",
        on network: NetworkServices? = nil,
        onBroadcast: () -> Void = {}
    ) async throws -> [TransferProgress] {
        let network = network ?? setup.network
        setup.watch.behaviour = behaviour
        let request = try transfer(setup, units: units)
        let review = await network.prepare(request)
        XCTAssertTrue(review.canSubmit, "\(review.issues)")
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(request, approval: .password(password)) {
            stages.append(stage)
            if case .broadcast = stage { onBroadcast() }
        }
        return stages
    }

    /// Whether the last transfer still stops the account's next one.
    private func sendIsHeld(_ setup: Setup) async -> Bool {
        let sent = setup.server.params(of: "author_submitAndWatchExtrinsic").count
        do { _ = try await send(setup, 0, units: "109"); return false }
        catch let WalletError.earlierTransfer(notice) {
            return notice.entries.map(\.state) == [.mayStillLand] && setup.server.params(of: "author_submitAndWatchExtrinsic").count == sent
        } catch { return false }
    }

    private func status(of setup: Setup) async throws -> ActivityStatus? {
        let items = try await setup.store.localActivity(setup.wallet.id)
        let hash = try XCTUnwrap(setup.watch.lastSubmitted.map { try Data(hexStringSSF: $0).blake2b32().toHex(includePrefix: true) })
        return items.first { $0.hash == hash }?.status
    }

    /// Settles the last transfer, as reconciliation does once its era has passed, so that the next one may go.
    private func release(_ setup: Setup) async throws {
        let hash = try XCTUnwrap(setup.watch.lastSubmitted.map { try Data(hexStringSSF: $0).blake2b32().toHex(includePrefix: true) })
        let item = try await setup.store.localActivity(setup.wallet.id).first { $0.hash == hash }
        try await setup.store.update(XCTUnwrap(item), status: .failed)
    }

    /// One vault for every outcome: unlocking it is the slow part.
    func testWatchedTransfersFinalizeFailOrEndUnknown() async throws {
        let setup = try await setUpNode()

        // Included, finalized and its dispatch confirmed from the block's events.
        let stages = try await send(setup, 0)
        let hash = try XCTUnwrap(setup.watch.lastSubmitted.map { try Data(hexStringSSF: $0).blake2b32().toHex(includePrefix: true) })
        XCTAssertEqual(stages.first, .signed)
        XCTAssertTrue(stages.contains { if case let .broadcast(broadcastHash, _) = $0 { return broadcastHash == hash }; return false })
        XCTAssertTrue(stages.contains(.included(blockHash: included)))
        XCTAssertEqual(stages.last, .finalized)
        let finalStatus = try await status(of: setup)
        XCTAssertEqual(finalStatus, .success)
        XCTAssertTrue(setup.server.methods.contains("chain_getBlock"), "the finalized block was read to confirm dispatch")
        // The subscription is released right after the outcome is known.
        let released = Date().addingTimeInterval(30)
        while !setup.server.methods.contains("author_unwatchExtrinsic"), Date() < released {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(setup.server.methods.contains("author_unwatchExtrinsic"), "the subscription is released")

        await setup.network.acknowledge([.init(chainID: setup.chain, hash: hash, message: .sent)])

        // The runtime reported a failed dispatch for it.
        let frozen = try await send(setup, 2, units: "101")
        XCTAssertEqual(frozen.last, .failed(reason: WalletError.transferRejected("Token.Frozen").localizedDescription))
        let frozenStatus = try await status(of: setup)
        XCTAssertEqual(frozenStatus, .failed)

        // The node accepted it and may have passed it on, so its later verdict is no proof.
        for verdict in ["invalid", "dropped"] {
            let removed = try await send(setup, ["ready", verdict] as [Any], units: "102")
            XCTAssertEqual(removed.last, .outcomeUnknown(reason: WalletError.network("The node removed the transaction from its pool. Check the explorer.").localizedDescription))
            let removedStatus = try await status(of: setup)
            XCTAssertEqual(removedStatus, .pending)
            let held = await sendIsHeld(setup)
            XCTAssertTrue(held)
            try await release(setup)
        }
        let usurped = try await send(setup, [["usurped": "0x" + String(repeating: "99", count: 32)]] as [Any], units: "104")
        XCTAssertEqual(usurped.last, .outcomeUnknown(reason: WalletError.network("The transaction left the watch queue. Check the explorer.").localizedDescription))
        let unknownStatus = try await status(of: setup)
        XCTAssertEqual(unknownStatus, .pending, "an unknown outcome stays pending for reconciliation")
        try await release(setup)

        // The connection is lost while watching.
        let lost = try await send(setup, "silent", units: "105") { setup.server.dropConnections() }
        guard case .outcomeUnknown = lost.last else { return XCTFail("\(lost)") }
        try await release(setup)

        // Nothing arrives before the deadline.
        let impatient = NetworkServices(store: setup.store, session: setup.session, tracking: .init(
            evmDeadline: 1, substrateDeadline: 0.5, firstDelay: 0.01, maximumDelay: 0.05
        ))
        let late = try await send(setup, "silent", units: "106", on: impatient)
        XCTAssertEqual(late.last, .outcomeUnknown(reason: WalletError.network("Still awaiting finality. Check the explorer.").localizedDescription))
        XCTAssertFalse(late.contains(.finalized))
    }
}
