import Foundation
import SSFExtrinsicKit
import SSFModels
import SSFUtils

/// What the gate reads from the chain before a new send.
protocol SubstratePendingSendLookup {
    func finalizedHead() async throws -> ExtrinsicFinalizedHead
    /// The sender's nonce in the state of `blockHash`: its extrinsics included up to that block, the pool not counted.
    func nonce(atBlockHash blockHash: String) async throws -> UInt32
}

/// Reads through the extrinsic service that signs for the sender.
struct SubstrateExtrinsicPendingSendLookup: SubstratePendingSendLookup {
    let service: SSFExtrinsicKit.ExtrinsicServiceProtocol

    func finalizedHead() async throws -> ExtrinsicFinalizedHead {
        try await withCheckedThrowingContinuation { continuation in
            service.fetchFinalizedHead(runningIn: .global()) { continuation.resume(with: $0) }
        }
    }

    func nonce(atBlockHash blockHash: String) async throws -> UInt32 {
        try await withCheckedThrowingContinuation { continuation in
            service.fetchSenderNonce(atBlockHash: blockHash, runningIn: .global()) { continuation.resume(with: $0) }
        }
    }
}

enum SubstrateSubmissionFailure {
    /// Whether the node refused the extrinsic, so that it cannot be included. Any other failure, a timeout or a lost
    /// connection above all, leaves the extrinsic possibly accepted.
    static func isDefiniteRefusal(_ error: Error) -> Bool {
        if let engineError = error as? JSONRPCEngineError {
            return engineError == .requestNotSent
        }
        if error is MutationAuthorizationError {
            // The last check before the socket write refused it; a write under way reports an unknown outcome instead.
            return true
        }
        guard let rpcError = error as? SSFUtils.JSONRPCError else {
            return false
        }
        let text = (rpcError.message + " " + (rpcError.data ?? "")).lowercased()
        switch rpcError.code {
        case 1010:
            // "Invalid Transaction", except a stale nonce: that nonce may be the earlier extrinsic's own.
            return !["stale", "outdated"].contains { text.contains($0) }
        case 1011, 1014:
            // The node could not validate it, or a transaction with the same nonce and a higher priority is in the
            // pool: this one was not imported.
            return true
        default:
            // 1012 temporarily banned and 1013 already imported mean the node has seen this very extrinsic.
            return false
        }
    }
}

/// The gate every Substrate extrinsic the app makes for an account passes, per (chain, sender): transfers through
/// `SubstrateTransferService`, everything else (swaps, liquidity, staking, claims) through `ExtrinsicService`.
///
/// Before the extrinsic leaves the app it records its hash, nonce and mortality. A node refusal removes the record; a
/// returned hash keeps it until `PendingSendReceipts` hears that the user saw the result, and any other failure keeps
/// it and is reported as `outcomeUnknown` with the hash. The next extrinsic of any kind from the same sender on the
/// same chain, from any wallet, first resolves what is recorded with `SubstratePendingSendGate`. Only a mortal
/// extrinsic is tracked: without a mortality end nothing is recorded or submitted.
struct SubstratePendingSendGuard {
    let journal: PendingSendJournal<SubstratePendingSendRecord>
    let lookup: SubstratePendingSendLookup
    var now: () -> Date = Date.init

    /// - Parameters:
    ///   - shownHash: the hash the receipt will show, as the node gave it; the record takes it when the chain hashes in
    ///     another way than blake2b. Nil when the node answered something else, a subscription id: no receipt could
    ///     name the extrinsic then, so its record goes as soon as the node took it.
    ///   - submit: builds, signs and submits the extrinsic. It must call the closure it is given with the signed
    ///     extrinsic's draft before the extrinsic leaves the app, and send nothing when that closure throws. What it
    ///     returns proves that the node took the extrinsic.
    func send<Submission>(
        scope: SubstratePendingSendScope,
        shownHash: (Submission) -> String?,
        submit: (@escaping ExtrinsicBeforeSubmissionClosure) async throws -> Submission
    ) async throws -> Submission {
        let key = scope.key
        guard PendingSendScopeRegistry.shared.begin(key) else {
            throw PendingSendError.priorSendUnresolved(canReplace: false)
        }
        defer { PendingSendScopeRegistry.shared.end(key) }

        try await resolve(scope: scope)

        let recorded = RecordedDraft()
        let journal = journal
        let now = now
        do {
            let submission = try await submit { draft in
                guard SubstratePendingSendGate.admitsTracking(mortalityEndBlock: draft.mortalityEndBlock) else {
                    throw PendingSendError.mortalEraUnavailable
                }
                let record = SubstratePendingSendRecord(
                    hash: draft.extrinsicHash,
                    nonce: draft.nonce,
                    mortalityEndBlock: draft.mortalityEndBlock,
                    recordedAt: now()
                )
                do {
                    try journal.save(record, for: key, now: now())
                } catch {
                    throw PendingSendError.recordUnavailable
                }
                recorded.set(record)
            }
            if let record = recorded.record {
                if let hash = shownHash(submission) {
                    if hash.lowercased() != record.hash.lowercased() {
                        try? journal.save(record.reported(as: hash), for: key, now: now())
                    }
                } else {
                    journal.remove(scope: key, now: now()) { $0.hash == record.hash }
                }
            }
            return submission
        } catch {
            guard let record = recorded.record else {
                // The extrinsic never left the app.
                if case .mortalEraUnavailable? = error as? ExtrinsicSubmissionTrackingError {
                    throw PendingSendError.mortalEraUnavailable
                }
                throw error
            }
            guard SubstrateSubmissionFailure.isDefiniteRefusal(error) else {
                throw PendingSendError.outcomeUnknown(hash: record.hash)
            }
            journal.remove(scope: key, now: now()) { $0.hash == record.hash }
            throw error
        }
    }

    /// Settles what is recorded for the account before a send; throws when the send must stop. An earlier extrinsic
    /// that was included, or may have been, keeps its record until the user has seen the stop that says so.
    private func resolve(scope: SubstratePendingSendScope) async throws {
        let entries: [String: SubstratePendingSendRecord]
        do {
            entries = try journal.records(now: now(), where: scope.owns(key:))
        } catch {
            throw PendingSendError.priorSendCheckFailed
        }
        guard !entries.isEmpty else {
            return
        }

        let resolution = await resolution(of: entries)
        for clearedKey in resolution.clearedKeys {
            journal.remove(scope: clearedKey, now: now()) { $0.hash == entries[clearedKey]?.hash }
        }

        switch resolution.decision {
        case let .priorSendIncluded(hash):
            throw PendingSendError.priorSendSucceeded(hash: hash)
        case let .priorSendUnverified(hash):
            throw PendingSendError.priorSendUnverified(hash: hash)
        case .refuseUnresolved:
            throw PendingSendError.priorSendUnresolved(canReplace: false)
        case .refuseLookupFailed:
            throw PendingSendError.priorSendCheckFailed
        case .noPriorSend, .priorSendExpired:
            return
        }
    }

    /// Reads the finalized head, then the sender's nonce in that block's state, and decides. A head that cannot be
    /// read stops the lookup. The pool is never asked: an extrinsic only in the pool may still expire unincluded.
    private func resolution(of entries: [String: SubstratePendingSendRecord]) async -> SubstratePriorSendResolution {
        let head: ExtrinsicFinalizedHead
        do {
            head = try await lookup.finalizedHead()
        } catch {
            return SubstratePendingSendGate.resolve(entries: entries, finalizedHead: .failed, accountNonce: .failed)
        }

        let nonce: SubstrateNonceLookup
        do {
            nonce = try .value(await lookup.nonce(atBlockHash: head.blockHash))
        } catch {
            nonce = .failed
        }
        return SubstratePendingSendGate.resolve(
            entries: entries,
            finalizedHead: .value(head.number),
            accountNonce: nonce
        )
    }
}

/// The record written for the submission under way, if any.
private final class RecordedDraft {
    private let lock = NSLock()
    private var stored: SubstratePendingSendRecord?

    var record: SubstratePendingSendRecord? {
        lock.withLock { stored }
    }

    func set(_ record: SubstratePendingSendRecord) {
        lock.withLock { stored = record }
    }
}

extension PendingSendJournals {
    static let substrateKey = "substrate.pending_send_journal.v1"

    /// Per (chain, sender), shared by transfers and every other extrinsic the app makes.
    static let substrate = PendingSendJournal<SubstratePendingSendRecord>(key: substrateKey)
}

extension SubstratePendingSendScope {
    /// Nil when the chain is unknown.
    init?(chainId: ChainModel.Id, sender: AccountId) {
        self.init(chainId: chainId, sender: sender.toHex(includePrefix: true))
    }
}
