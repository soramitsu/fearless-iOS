import CryptoKit
import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SolanaTransferTests: XCTestCase {
    private struct NodeState {
        var genesis = "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d"
        var fee: UInt64 = 5000
        var replyLost = false
        var finalized = true
        var height = 100
        var firstAvailableSlot = 1
        var signature: String?
        var blockhash = "3ARMH9zfVCnU2TKiphU4xcEyWdA45fc1sjKEtYMdf3gr"
        var feeMessage: Data?
        var senderOwner = String(repeating: "1", count: 32)
        var recipientOwner: String?
        var executable = false
        var submissions = 0
        var calls: [String] = []
    }

    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let password = "Solana-Fixture-Only-2026"
    private let recipient = "4wBqpZM9xaSheZzJSMawUKKwhdpChKbZ5eu5ky4Vigw"
    private let node = Locked(NodeState())
    private var store: EngineStore!
    private var network: NetworkServices!

    override func setUp() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: cfg)
        store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session))
        network = NetworkServices(store: store, session: session, tracking: .init(
            evmDeadline: 2, substrateDeadline: 2, firstDelay: 0.01, maximumDelay: 0.03
        ))
        EngineStubURLProtocol.install { [node] request in
            let body = try EngineStubURLProtocol.body(request)
            let method = try XCTUnwrap(body["method"] as? String)
            let params = try XCTUnwrap(body["params"] as? [Any])
            node.mutate { $0.calls.append(method) }
            let result: Any
            switch method {
            case "getGenesisHash": result = node.value.genesis
            case "getAccountInfo":
                let value: Any
                if params.first as? String == "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk" {
                    value = ["owner": node.value.senderOwner, "executable": false, "space": 0, "lamports": 1_000_000_000] as [String: Any]
                } else if let owner = node.value.recipientOwner {
                    value = ["owner": owner, "executable": node.value.executable, "space": 0, "lamports": 890_880] as [String: Any]
                } else {
                    value = NSNull()
                }
                result = ["context": ["slot": node.value.height], "value": value] as [String: Any]
            case "getLatestBlockhash":
                result = ["context": ["slot": node.value.height], "value": ["blockhash": node.value.blockhash, "lastValidBlockHeight": node.value.height + 150] as [String: Any]]
            case "getEpochInfo": result = ["blockHeight": node.value.height, "absoluteSlot": node.value.height + 1]
            case "getFirstAvailableBlock": result = node.value.firstAvailableSlot
            case "getFeeForMessage":
                let base64 = try XCTUnwrap(params.first as? String)
                let msg = try XCTUnwrap(Data(base64Encoded: base64))
                node.mutate { $0.feeMessage = msg }
                result = ["context": ["slot": node.value.height], "value": node.value.fee] as [String: Any]
            case "getMinimumBalanceForRentExemption": result = 890_880
            case "sendTransaction":
                let base64 = try XCTUnwrap(params.first as? String)
                let wire = try XCTUnwrap(Data(base64Encoded: base64))
                let options = try XCTUnwrap(params.last as? [String: Any])
                XCTAssertEqual(options["skipPreflight"] as? Bool, false)
                XCTAssertEqual(options["encoding"] as? String, "base64")
                XCTAssertEqual(options["preflightCommitment"] as? String, "confirmed")
                XCTAssertEqual(wire.first, 1)
                let sig = Data(wire.dropFirst().prefix(64))
                let message = Data(wire.dropFirst(65))
                XCTAssertEqual(message, node.value.feeMessage)
                let payer = try Curve25519.Signing.PublicKey(rawRepresentation: message.dropFirst(4).prefix(32))
                XCTAssertTrue(payer.isValidSignature(sig, for: message))
                let hash = SolanaWire.base58(sig)
                node.mutate { $0.signature = hash; $0.submissions += 1 }
                if node.value.replyLost {
                    throw URLError(.networkConnectionLost)
                }
                result = hash
            case "getSignatureStatuses":
                XCTAssertEqual(params.first as? [String], node.value.signature.map { [$0] })
                XCTAssertEqual((params.last as? [String: Bool])?["searchTransactionHistory"], true)
                let status: Any = node.value.finalized
                    ? ["slot": 110, "confirmationStatus": "finalized", "err": NSNull()] as [String: Any] : NSNull()
                result = ["context": ["slot": node.value.height + 1], "value": [status]] as [String: Any]
            default: throw URLError(.unsupportedURL)
            }
            return ["id": 1, "jsonrpc": "2.0", "result": result] as [String: Any]
        }
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func request() async throws -> TransferRequest {
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "Published vector", source: .mnemonic(
            words: Array(repeating: "abandon", count: 11) + ["about"], options: .standard
        ))
        return try TransferRequest(
            walletID: wallet.id,
            assetID: .native(.solanaMainnet),
            recipient: recipient,
            amount: XCTUnwrap(TokenAmount(units: "123456789", decimals: 9))
        )
    }

    func testFundedTransferQuotesExactLamportsRequiresApprovalAndReachesFinality() async throws {
        let req = try await request()
        var draft = req
        draft.recipient = ""
        draft.amount = try XCTUnwrap(TokenAmount(units: "0", decimals: 9))
        let empty = await network.prepare(draft)
        XCTAssertFalse(empty.canSubmit)
        XCTAssertEqual(empty.maxSendable?.units, "999995000")
        let prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertEqual(prepared.fee?.amount.units, "5000")
        do {
            _ = try await network.submit(req, approval: .password("incorrect"))
            XCTFail("Signed without approval")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        XCTAssertEqual(node.value.submissions, 0)
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(req, approval: .password(password)) {
            stages.append(stage)
        }
        XCTAssertEqual(stages.first, .signed)
        XCTAssertEqual(stages.last, .finalized)
        XCTAssertEqual(node.value.submissions, 1)
        let rows = try await store.localActivity(req.walletID)
        XCTAssertEqual(rows.first?.hash, node.value.signature)
        XCTAssertEqual(rows.first?.status, .success)
        XCTAssertEqual(rows.first?.amount.units, "123456789")
        XCTAssertEqual(rows.first?.fee?.units, "5000")
    }

    func testProgramOwnedSenderShowsItsBalanceButCannotSpendIt() async throws {
        let req = try await request()
        node.mutate { $0.senderOwner = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA" }
        let result = await network.balances(of: req.walletID, assets: [req.assetID])
        let balance = try XCTUnwrap(result[req.assetID]).get()
        XCTAssertEqual(balance.total.units, "1000000000")
        XCTAssertEqual(balance.transferable.units, "0")
        let prepared = await network.prepare(req)
        XCTAssertFalse(prepared.canSubmit)
        XCTAssertEqual(prepared.maxSendable?.units, "0")
        do {
            _ = try await network.submit(req, approval: .password(password))
            XCTFail("Submitted from a program-owned account")
        } catch { guard case WalletError.transferRejected = error else { return XCTFail("\(error)") } }
        XCTAssertNil(node.value.signature)
        XCTAssertEqual(node.value.submissions, 0)
    }

    func testPayingTokenAccountOrExecutableProgramIsBlockedBeforeSigning() async throws {
        let req = try await request()
        for owner in ["TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA", "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb"] {
            node.mutate { $0.recipientOwner = owner }
            let rejected = await network.prepare(req)
            XCTAssertFalse(rejected.canSubmit)
        }
        node.mutate { $0.recipientOwner = String(repeating: "1", count: 32); $0.executable = true }
        let executable = await network.prepare(req)
        XCTAssertFalse(executable.canSubmit)
        XCTAssertEqual(node.value.submissions, 0)
    }

    func testFeeIncreaseAndWrongClusterStopSubmission() async throws {
        let req = try await request()
        let prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        node.mutate { $0.fee += 1 }
        do {
            _ = try await network.submit(req, approval: .password(password))
            XCTFail("Signed at a higher fee")
        } catch { guard case WalletError.transferRejected = error else { return XCTFail("\(error)") } }
        XCTAssertEqual(node.value.submissions, 0)

        node.mutate { $0.genesis = "EtWTRABZaYq6iMfeYKouRu166VU2xqa1" }
        // Use a cold RPC client so no earlier identity probe is cached.
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [EngineStubURLProtocol.self]
        let fresh = NetworkServices(store: store, session: URLSession(configuration: cfg))
        let snapshot = node.value.calls.count
        let rejected = await fresh.prepare(req)
        XCTAssertFalse(rejected.canSubmit)
        XCTAssertEqual(Set(node.value.calls.dropFirst(snapshot)), ["getGenesisHash"])
    }

    func testLostSubmissionReplyRemainsPendingAndReconcilesTheLocalSignature() async throws {
        let req = try await request()
        node.mutate { $0.replyLost = true; $0.finalized = false }
        let prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(req, approval: .password(password)) {
            stages.append(stage)
        }
        guard case .outcomeUnknown? = stages.last else { return XCTFail("\(stages)") }
        let pending = try await store.localActivity(req.walletID)
        XCTAssertEqual(pending.map(\.status), [.pending])
        XCTAssertEqual(pending.first?.hash, node.value.signature)
        // A new blockhash changes the wire signature, but the previous identical transfer may have landed.
        node.mutate { $0.blockhash = SolanaWire.base58(Data(repeating: 77, count: 32)) }
        _ = await network.prepare(req)
        do {
            let retry = try await network.submit(req, approval: .password(password))
            for try await _ in retry {}
            XCTFail("The same transfer was submitted again while its outcome was unknown")
        } catch { guard case WalletError.transferRejected = error else { return XCTFail("\(error)") } }
        XCTAssertEqual(node.value.submissions, 1)
        node.mutate { $0.finalized = true }
        await network.reconcileAfterUnlock()
        let reconciled = try await store.localActivity(req.walletID)
        XCTAssertEqual(reconciled.map(\.status), [.success])
        XCTAssertEqual(node.value.submissions, 1)
    }

    func testDeletingAndRestoringSignerPreservesPendingPaymentAndPreventsDuplicate() async throws {
        var req = try await request()
        let originalID = req.walletID
        node.mutate { $0.replyLost = true; $0.finalized = false }
        _ = await network.prepare(req)
        let stream = try await network.submit(req, approval: .password(password))
        for try await _ in stream {}
        try await store.deleteWallet(originalID)

        let other = try await store.addWallet(name: "Other signer", source: .seed(
            hex: String(repeating: "01", count: 32), ecosystem: .solana, options: .standard
        ))
        let unrelated = try await store.localActivity(other.id)
        XCTAssertTrue(unrelated.isEmpty)
        let restored = try await store.addWallet(name: "Restored signer", source: .mnemonic(
            words: Array(repeating: "abandon", count: 11) + ["about"], options: .standard
        ))
        XCTAssertNotEqual(restored.id, originalID)
        let awaiting = try await store.localActivity(restored.id)
        XCTAssertEqual(awaiting.map(\.status), [.pending])
        XCTAssertEqual(awaiting.first?.hash, node.value.signature)

        req.walletID = restored.id
        node.mutate { $0.blockhash = SolanaWire.base58(Data(repeating: 88, count: 32)) }
        _ = await network.prepare(req)
        do {
            let retry = try await network.submit(req, approval: .password(password))
            for try await _ in retry {}
            XCTFail("The restored wallet repeated its pending payment")
        } catch { guard case WalletError.transferRejected = error else { return XCTFail("\(error)") } }
        XCTAssertEqual(node.value.submissions, 1)
        node.mutate { $0.finalized = true }
        await network.reconcileAfterUnlock()
        let finalized = try await store.localActivity(restored.id)
        XCTAssertEqual(finalized.map(\.status), [.success])
    }

    func testExpiredUnseenTransferRequiresAvailableHistoryBeforeRetry() async throws {
        let req = try await request()
        node.mutate { $0.replyLost = true; $0.finalized = false }
        _ = await network.prepare(req)
        let stream = try await network.submit(req, approval: .password(password))
        for try await _ in stream {}
        node.mutate { $0.height = 251; $0.firstAvailableSlot = 105 }
        await network.reconcileAfterUnlock()
        let unresolved = try await store.localActivity(req.walletID)
        XCTAssertEqual(unresolved.map(\.status), [.pending])

        node.mutate { $0.firstAvailableSlot = 99 }
        await network.reconcileAfterUnlock()
        let expired = try await store.localActivity(req.walletID)
        XCTAssertEqual(expired.map(\.status), [.failed])
        node.mutate {
            $0.replyLost = false
            $0.finalized = true
            $0.blockhash = SolanaWire.base58(Data(repeating: 77, count: 32))
        }
        _ = await network.prepare(req)
        let retry = try await network.submit(req, approval: .password(password))
        var stages: [TransferProgress] = []
        for try await stage in retry { stages.append(stage) }
        XCTAssertEqual(stages.last, .finalized)
        XCTAssertEqual(node.value.submissions, 2)
    }
}
