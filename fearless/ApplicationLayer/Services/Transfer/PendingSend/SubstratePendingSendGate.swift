import Foundation

/// A Substrate extrinsic the node may have accepted. It is written before the submission and holds public data only.
struct SubstratePendingSendRecord: Codable, Equatable {
    /// 0x-prefixed blake2b-256 of the encoded extrinsic, as the node reports it.
    let hash: String
    let nonce: UInt32
    /// The first block that can no longer include the extrinsic (era birth plus period); nil for an immortal one.
    let mortalityEndBlock: UInt64?
    let recordedAt: Date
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
    /// extrinsic, or another one at its nonce. It is reported once with its hash and cleared; this send stops.
    case priorSendIncluded(hash: String)
    /// The nonce did not move and the finalized head is past the extrinsic's mortality, so no block can include it
    /// any more: cleared, and this send continues.
    case priorSendExpired
    /// The earlier extrinsic can still be included: refused; the record stays.
    case refuseUnresolved
    /// The head or the nonce could not be read: refused; the record stays.
    case refuseLookupFailed

    var clearsRecord: Bool {
        switch self {
        case .priorSendIncluded, .priorSendExpired:
            return true
        case .noPriorSend, .refuseUnresolved, .refuseLookupFailed:
            return false
        }
    }

    var stopsSend: Bool {
        switch self {
        case .priorSendIncluded, .refuseUnresolved, .refuseLookupFailed:
            return true
        case .noPriorSend, .priorSendExpired:
            return false
        }
    }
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
    /// finalized block. A nonce below the recorded one counts as not moved: once the mortality has passed, no block
    /// can include the extrinsic either way. An immortal extrinsic never expires, so only a moved nonce settles it.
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
        if let mortalityEnd = record.mortalityEndBlock, head > mortalityEnd {
            return .priorSendExpired
        }
        return .refuseUnresolved
    }
}
