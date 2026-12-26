import Foundation

/// A Substrate extrinsic the node may have accepted. It is written before the submission and holds public data only.
struct SubstratePendingSendRecord: Codable, Equatable {
    /// 0x-prefixed blake2b-256 of the encoded extrinsic, or the hash the node reported when its chain has another one.
    let hash: String
    let nonce: UInt32
    /// The first block that can no longer include the extrinsic (era birth plus period); nil for an immortal one.
    let mortalityEndBlock: UInt64?
    let recordedAt: Date

    /// The same extrinsic under the hash the node reported.
    func reported(as hash: String) -> SubstratePendingSendRecord {
        SubstratePendingSendRecord(
            hash: hash,
            nonce: nonce,
            mortalityEndBlock: mortalityEndBlock,
            recordedAt: recordedAt
        )
    }
}

/// The account on the chain a pending extrinsic belongs to, and the key of its journal entry.
///
/// One key signs for the account in every wallet it was imported into, and every extrinsic of the account takes a
/// nonce from the same sequence, so the wallet is no part of it: a transfer, a stake and a swap of one account on
/// one chain hold each other, whichever wallet sends them.
struct SubstratePendingSendScope: Hashable {
    static let prefix = "substrate"

    /// The chain's genesis hash, lowercased, without `0x`.
    let chainId: String
    /// The sender's account id, 0x-prefixed lowercased hex.
    let sender: String

    /// Nil without a chain or a sender: such a send could not be told from another account's.
    init?(chainId: String, sender: String) {
        let chain = Self.normalized(chainId)
        let account = Self.normalized(sender)
        guard !chain.isEmpty, !account.isEmpty else {
            return nil
        }
        self.chainId = chain
        self.sender = "0x" + account
    }

    var key: String {
        [Self.prefix, chainId, sender].joined(separator: ":")
    }

    /// Whether the journal entry at `key` records an extrinsic of this account on this chain.
    ///
    /// Earlier versions wrote `substrate:<wallet>:<chain>:<sender>`. Those entries are not rewritten: each keeps its
    /// own key, still holds the account, and is settled on its own, so two wallets' records of one account are both
    /// kept and no hash is lost.
    func owns(key: String) -> Bool {
        let parts = key.components(separatedBy: ":")
        guard parts.count >= 3, parts[0] == Self.prefix else {
            return false
        }
        return Self.normalized(parts[parts.count - 2]) == chainId
            && "0x" + Self.normalized(parts[parts.count - 1]) == sender
    }

    private static func normalized(_ hex: String) -> String {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("0x") ? String(trimmed.dropFirst(2)) : trimmed
    }
}

/// The number of the chain's finalized head.
enum SubstrateHeadLookup: Equatable {
    case value(UInt64)
    case failed
}

/// The sender's nonce in the finalized head's state (`AccountNonceApi_account_nonce` at that block), asked for after
/// the head. Not `system_accountNextIndex`: it counts the pool, where an extrinsic can still expire unincluded.
enum SubstrateNonceLookup: Equatable {
    case value(UInt32)
    case failed
}

enum SubstratePriorSendDecision: Equatable {
    /// Nothing is recorded.
    case noPriorSend
    /// The account's nonce in the finalized head moved past the recorded one: a finalized block included the earlier
    /// extrinsic, or another one at its nonce. This send stops and says so with its hash; the record stays until the
    /// user has seen that.
    case priorSendIncluded(hash: String)
    /// The nonce is still the recorded one and the finalized head is past the extrinsic's mortality, so no block
    /// included it and none can any more: cleared, and this send continues.
    case priorSendExpired
    /// The mortality is over, but the nonce does not say what happened. An account whose balance fell below the
    /// existential deposit is removed, and its nonce starts again at 0, whether or not the extrinsic that emptied it
    /// was this one. This send stops and says so with its hash; the record stays until the user has seen that.
    case priorSendUnverified(hash: String)
    /// The earlier extrinsic can still be included: refused; the record stays.
    case refuseUnresolved
    /// The head or the nonce could not be read: refused; the record stays.
    case refuseLookupFailed

    /// The record goes without a word: the extrinsic was never included. One that was included, or may have been, stays
    /// until the user has seen the stop that says so.
    var clearsRecord: Bool {
        switch self {
        case .priorSendExpired:
            return true
        case .noPriorSend, .priorSendIncluded, .priorSendUnverified, .refuseUnresolved, .refuseLookupFailed:
            return false
        }
    }

    var stopsSend: Bool {
        switch self {
        case .priorSendIncluded, .priorSendUnverified, .refuseUnresolved, .refuseLookupFailed:
            return true
        case .noPriorSend, .priorSendExpired:
            return false
        }
    }
}

/// What a new send does about every extrinsic recorded for its account, and which entries go.
struct SubstratePriorSendResolution: Equatable {
    let decision: SubstratePriorSendDecision
    /// The journal keys to remove before the send stops or goes on. Every other entry stays.
    let clearedKeys: Set<String>
}

enum SubstratePendingSendGate {
    /// Whether a signed extrinsic may be recorded and submitted: only one with a known mortality end. An immortal one
    /// never expires, so a submission whose outcome is unknown would hold its account until the nonce moved.
    static func admitsTracking(mortalityEndBlock: UInt64?) -> Bool {
        mortalityEndBlock != nil
    }

    /// Decides what a new send from the record's account may do.
    ///
    /// The nonce is the one in the finalized head's own state, read after the head: a nonce that has not moved in a
    /// finalized head past the mortality cannot move for this extrinsic any more, and a moved one was included in a
    /// finalized block. That holds only for a nonce that never goes back. One below the recorded one did, because the
    /// chain removed the account, and one of 0 may have: neither tells an included extrinsic from one that was not.
    /// An immortal extrinsic never expires, so only a moved nonce settles it.
    static func decide(
        record: SubstratePendingSendRecord?,
        finalizedHead: SubstrateHeadLookup,
        accountNonce: SubstrateNonceLookup
    ) -> SubstratePriorSendDecision {
        guard let record else {
            return .noPriorSend
        }
        guard case let .value(head) = finalizedHead, case let .value(nonce) = accountNonce else {
            return .refuseLookupFailed
        }
        if nonce > record.nonce {
            return .priorSendIncluded(hash: record.hash)
        }
        guard let mortalityEnd = record.mortalityEndBlock, head > mortalityEnd else {
            return .refuseUnresolved
        }
        return nonce == record.nonce && nonce > 0 ? .priorSendExpired : .priorSendUnverified(hash: record.hash)
    }

    /// Settles all of an account's entries with one reading of the chain. There is more than one only when wallets
    /// that share the account recorded their sends under the keys of an earlier version.
    ///
    /// One entry that can still be included refuses the send. An included entry, or one that can't be told, comes
    /// first, one at a time and in nonce order: it stays until the user has seen its hash, so every hash is told. An
    /// expired entry goes as soon as it is seen expired: its nonce is free again, and a later extrinsic at that nonce
    /// must not be reported as this one.
    static func resolve(
        entries: [String: SubstratePendingSendRecord],
        finalizedHead: SubstrateHeadLookup,
        accountNonce: SubstrateNonceLookup
    ) -> SubstratePriorSendResolution {
        let decided = entries
            .sorted { ($0.value.nonce, $0.value.hash, $0.key) < ($1.value.nonce, $1.value.hash, $1.key) }
            .map { entry in
                (key: entry.key, decision: decide(
                    record: entry.value,
                    finalizedHead: finalizedHead,
                    accountNonce: accountNonce
                ))
            }
        let expired = Set(decided.filter { $0.decision == .priorSendExpired }.map(\.key))

        if decided.contains(where: { $0.decision == .refuseLookupFailed }) {
            return SubstratePriorSendResolution(decision: .refuseLookupFailed, clearedKeys: [])
        }
        for (_, decision) in decided {
            switch decision {
            case .priorSendIncluded, .priorSendUnverified:
                return SubstratePriorSendResolution(decision: decision, clearedKeys: expired)
            case .noPriorSend, .priorSendExpired, .refuseUnresolved, .refuseLookupFailed:
                continue
            }
        }
        if decided.contains(where: { $0.decision == .refuseUnresolved }) {
            return SubstratePriorSendResolution(decision: .refuseUnresolved, clearedKeys: expired)
        }
        return SubstratePriorSendResolution(
            decision: expired.isEmpty ? .noPriorSend : .priorSendExpired,
            clearedKeys: expired
        )
    }
}
