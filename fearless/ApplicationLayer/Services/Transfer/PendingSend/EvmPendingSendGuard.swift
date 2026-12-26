import Foundation
import SSFModels
import Web3

/// What an EVM node says about a recorded send.
protocol EvmPendingSendLookup {
    /// The sender's mined transaction count (`eth_getTransactionCount` at `latest`).
    func latestNonce(of address: EthereumAddress) async throws -> UInt64
    /// The receipt status of `hash`: nil while it has no receipt, else whether it succeeded.
    func receiptStatus(of hash: String) async throws -> Bool?
}

enum EvmPendingSendLookupError: Error {
    case unreadableNonce
}

extension BaseEthereumService: EvmPendingSendLookup {
    func latestNonce(of address: EthereumAddress) async throws -> UInt64 {
        let count: EthereumQuantity = try await withCheckedThrowingContinuation { continuation in
            ws.getTransactionCount(address: address, block: .latest) { response in
                switch response.status {
                case let .success(count):
                    continuation.resume(returning: count)
                case let .failure(error):
                    continuation.resume(throwing: error)
                }
            }
        }
        guard let value = UInt64(exactly: count.quantity) else {
            throw EvmPendingSendLookupError.unreadableNonce
        }
        return value
    }

    func receiptStatus(of hash: String) async throws -> Bool? {
        let transactionHash = try EthereumData(Array(Data(hexStringSSF: hash)))
        let receipt: EthereumTransactionReceiptObject? = try await withCheckedThrowingContinuation { continuation in
            ws.getTransactionReceipt(transactionHash: transactionHash) { response in
                switch response.status {
                case let .success(receipt):
                    continuation.resume(returning: receipt)
                case let .failure(error):
                    if case .emptyResponse? = error as? Web3Response<EthereumTransactionReceiptObject?>.Error {
                        // A `null` result: the node knows no mined transaction with this hash.
                        continuation.resume(returning: nil)
                    } else {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
        guard let receipt else {
            return nil
        }
        // Receipts from before Byzantium carry no status. Such a transaction was mined, and whether it reverted is
        // unknown, so it counts as one that went through: nothing more is sent on its account.
        guard let status = receipt.status else {
            return true
        }
        return status.quantity == 1
    }
}

/// How a broadcast that did not return a hash ended.
enum EvmBroadcastFailure {
    /// True when the node refused the transaction, or the wallet stopped before handing it over: it is in no pool and
    /// can never be mined. Everything else, a timeout, a dropped connection, `already known`, `nonce too low` or a
    /// node error the wallet does not know, may hide an accepted transaction.
    static func isDefiniteRefusal(_ error: Error) -> Bool {
        if error is CancellationError {
            // Checked before the request leaves; once it has left the node's answer is awaited.
            return true
        }
        if let nodeError = error as? EthereumNodeError {
            // The node serves another network or did not say which: no request was sent to it.
            return nodeError != .timeout
        }
        guard let rpcError = error as? RPCResponse<EthereumData>.Error else {
            return false
        }
        let message = rpcError.message.lowercased()
        if inDoubtMarkers.contains(where: { message.contains($0) }) {
            return false
        }
        return refusalMarkers.contains { message.contains($0) }
    }

    /// The transaction, or one at its nonce, may already be pending or mined.
    static let inDoubtMarkers = [
        "already known", "known transaction", "already imported", "already exists", "nonce too low", "timeout"
    ]

    /// Validation errors nodes return before a transaction enters their pool.
    static let refusalMarkers = [
        "insufficient funds", "intrinsic gas too low", "gas limit", "underpriced", "fee cap", "max fee per gas",
        "max priority fee", "tip higher", "exceeds the configured cap", "invalid sender", "invalid chain", "chain id",
        "nonce too high", "oversized data", "negative value", "gas uint64 overflow", "txpool is full",
        "transaction pool is full", "execution reverted"
    ]
}

/// Lets only one send per sender and chain run in this process at a time.
final class PendingSendScopeRegistry {
    static let shared = PendingSendScopeRegistry()

    private let lock = NSLock()
    private var active: Set<String> = []

    func begin(_ scope: String) -> Bool {
        lock.withLock { active.insert(scope).inserted }
    }

    func end(_ scope: String) {
        lock.withLock { _ = active.remove(scope) }
    }
}

/// How the receipts are read when the nonce is used and none shows. Public endpoints spread requests over several
/// nodes, and one that is a block behind the node that gave the nonce has the receipt a moment later.
struct EvmReceiptReads {
    /// Reads in all, the first included.
    var count = 4
    var interval: TimeInterval = 2
    var sleep: (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    static let standard = EvmReceiptReads()
}

/// The one gate every EVM send of the wallet passes: transfers, NFT transfers and WalletConnect transactions.
///
/// Before broadcasting it records the signed transaction for the (chain, sender) pair. A node refusal removes the
/// record; a returned hash keeps it until `PendingSendReceipts` hears that the user saw the result, or the dApp got it,
/// and any other failure keeps it and is reported as `outcomeUnknown` with the hash. The next send from the same sender
/// on the same chain first resolves the record with `EvmPendingSendGate`.
struct EvmPendingSendGuard {
    let journal: PendingSendJournal<EvmPendingSendRecord>
    let lookup: EvmPendingSendLookup
    var receiptReads: EvmReceiptReads = .standard
    var now: () -> Date = Date.init

    /// - Parameters:
    ///   - intent: what the send does; it must match the signed transaction.
    ///   - sign: builds and signs the transaction. It is given the nonce it must use, or nil for the next pending one.
    ///   - broadcast: hands the signed transaction to the node and returns the hash the node reports.
    func send(
        chainId: String,
        sender: EthereumAddress,
        intent: EvmSendIntent,
        sign: (UInt64?) async throws -> EthereumSignedTransaction,
        broadcast: (EthereumSignedTransaction) async throws -> EthereumData
    ) async throws -> EthereumData {
        let scope = PendingSendJournals.evmScope(chainId: chainId, sender: sender.hex(eip55: false))
        guard PendingSendScopeRegistry.shared.begin(scope) else {
            throw PendingSendError.priorSendUnresolved(canReplace: false)
        }
        defer { PendingSendScopeRegistry.shared.end(scope) }

        let replaced = try await resolve(scope: scope, sender: sender, intent: intent)
        let requiredNonce = replaced?.nonce

        let signed = try await sign(requiredNonce)
        try Task.checkCancellation()
        guard let nonce = UInt64(exactly: signed.nonce.quantity),
              requiredNonce.map({ $0 == nonce }) ?? true,
              Self.intent(of: signed) == intent else {
            // A transaction other than the one decided on: it is not sent.
            throw PendingSendError.priorSendUnresolved(canReplace: false)
        }

        let hash = try Self.hash(of: signed)
        let record = EvmPendingSendRecord(
            hash: hash,
            nonce: nonce,
            intent: intent,
            recordedAt: now(),
            earlierHashes: replaced?.transferHashes.filter { $0 != hash } ?? [],
            cancelHashes: replaced?.cancelHashes ?? []
        )
        do {
            try journal.save(record, for: scope, now: now())
        } catch {
            throw PendingSendError.recordUnavailable
        }

        do {
            return try await broadcast(signed)
        } catch {
            guard EvmBroadcastFailure.isDefiniteRefusal(error) else {
                throw PendingSendError.outcomeUnknown(hash: hash)
            }
            if let replaced {
                // The refused replacement leaves the transactions it would have replaced as they were.
                try? journal.save(replaced, for: scope, now: now())
            } else {
                journal.remove(scope: scope, now: now()) { $0.hash == record.hash }
            }
            throw error
        }
    }

    /// Settles the scope's record for a send that is prepared now and signed later, as a WalletConnect request is.
    /// Returns the nonce the send must use, or nil for the next pending one; throws when the send must stop.
    /// `send` checks again when it is signed.
    func requiredNonce(chainId: String, sender: EthereumAddress, intent: EvmSendIntent) async throws -> UInt64? {
        let scope = PendingSendJournals.evmScope(chainId: chainId, sender: sender.hex(eip55: false))
        guard PendingSendScopeRegistry.shared.begin(scope) else {
            throw PendingSendError.priorSendUnresolved(canReplace: false)
        }
        defer { PendingSendScopeRegistry.shared.end(scope) }

        return try await resolve(scope: scope, sender: sender, intent: intent)?.nonce
    }

    /// Settles the scope's record before a send. Returns the record the send replaces at its nonce, or nil when the
    /// send takes the next pending nonce; throws when the send must stop.
    private func resolve(
        scope: String,
        sender: EthereumAddress,
        intent: EvmSendIntent
    ) async throws -> EvmPendingSendRecord? {
        let previous: EvmPendingSendRecord?
        do {
            previous = try journal.record(for: scope, now: now())
        } catch {
            throw PendingSendError.priorSendCheckFailed
        }

        let decision = await decide(previous: previous, intent: intent, sender: sender)
        if decision.clearsRecord, let previous {
            journal.remove(scope: scope, now: now()) { $0.hash == previous.hash }
        }

        switch decision {
        case let .priorSendSucceeded(hash):
            throw PendingSendError.priorSendSucceeded(hash: hash)
        case let .priorSendUnverified(hash):
            throw PendingSendError.priorSendUnverified(hash: hash)
        case let .priorSendCancelled(hash):
            throw PendingSendError.priorSendCancelled(hash: hash)
        case .refuseUnresolved:
            throw PendingSendError.priorSendUnresolved(canReplace: true)
        case .refuseCancelPending:
            // The person cancelled the transfer: it is never signed again, and nothing else goes until one of the
            // recorded transactions is mined, or the nonce was used and the person has seen that.
            throw PendingSendError.priorSendUnresolved(canReplace: false)
        case .refuseLookupFailed:
            throw PendingSendError.priorSendCheckFailed
        case .replace:
            return previous
        case .noPriorSend, .priorSendReverted:
            return nil
        }
    }

    /// Reads the latest nonce, then the receipts of the recorded transactions, and decides.
    private func decide(
        previous: EvmPendingSendRecord?,
        intent: EvmSendIntent,
        sender: EthereumAddress
    ) async -> EvmPriorSendDecision {
        guard let previous else {
            return .noPriorSend
        }

        let (latestNonce, receipt) = await settlement(of: previous, sender: sender)
        return EvmPendingSendGate.decide(
            record: previous,
            intent: intent,
            latestNonce: latestNonce,
            receipt: receipt,
            now: now()
        )
    }

    /// The latest nonce, then the receipts of every recorded transaction, cancels included. A nonce that cannot be
    /// read stops the lookup. A used nonce without a receipt is no answer yet: the receipts are read again a few times
    /// before nobody can tell. A read that fails, or a wait that is cancelled, is a failed lookup.
    func settlement(
        of record: EvmPendingSendRecord,
        sender: EthereumAddress
    ) async -> (EvmNonceLookup, EvmReceiptLookup) {
        let latestNonce: EvmNonceLookup
        do {
            latestNonce = try .value(await lookup.latestNonce(of: sender))
        } catch {
            return (.failed, .failed)
        }

        var receipt = await firstReceipt(of: record)
        guard case let .value(mined) = latestNonce, mined > record.nonce else {
            return (latestNonce, receipt)
        }
        var reads = 1
        while receipt == .notFound, reads < receiptReads.count {
            do {
                try await receiptReads.sleep(receiptReads.interval)
            } catch {
                return (latestNonce, .failed)
            }
            receipt = await firstReceipt(of: record)
            reads += 1
        }
        return (latestNonce, receipt)
    }

    private func firstReceipt(of record: EvmPendingSendRecord) async -> EvmReceiptLookup {
        for hash in record.allHashes {
            do {
                if let succeeded = try await lookup.receiptStatus(of: hash) {
                    return .found(hash: hash, succeeded: succeeded)
                }
            } catch {
                return .failed
            }
        }
        return .notFound
    }

    static func intent(of transaction: EthereumSignedTransaction) -> EvmSendIntent {
        EvmSendIntent(
            to: transaction.to?.hex(eip55: false) ?? "0x",
            value: transaction.value.quantity.description,
            data: transaction.data.hex()
        )
    }

    /// The hash nodes give the transaction: keccak-256 of its signed encoding.
    static func hash(of transaction: EthereumSignedTransaction) throws -> String {
        try Data(transaction.rawTransaction().bytes).keccak256().toHex(includePrefix: true)
    }
}
