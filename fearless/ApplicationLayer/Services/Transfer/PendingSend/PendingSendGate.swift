import Foundation

// The decisions that keep a send whose outcome the wallet could not learn from being paid twice. They are pure
// functions of what was recorded before the broadcast and what the node answered afterwards, so every branch can be
// tested and recorded without a network.

// MARK: - EVM

/// What an EVM transaction does once mined: the address it is sent to (the recipient, or the token contract), the
/// value in wei and the call data. Two sends with the same intent move the same funds the same way, so one may replace
/// the other at the same nonce.
struct EvmSendIntent: Codable, Equatable {
    /// 0x-prefixed lowercase hex of the 20-byte address.
    let to: String // swiftlint:disable:this identifier_name
    /// Decimal digits of the value in wei.
    let value: String
    /// 0x-prefixed lowercase hex of the call data; "0x" for none.
    let data: String

    // swiftlint:disable:next identifier_name
    init(to: String, value: String, data: String) {
        self.to = Self.normalizedHex(to)
        self.value = value
        self.data = Self.normalizedHex(data)
    }

    private static func normalizedHex(_ value: String) -> String {
        let lowercased = value.lowercased()
        return lowercased.hasPrefix("0x") ? lowercased : "0x" + lowercased
    }
}

/// An EVM send the node may have accepted. It is written before the broadcast and holds public data only.
struct EvmPendingSendRecord: Codable, Equatable {
    /// The transaction signed last at `nonce` for `intent`.
    let hash: String
    let nonce: UInt64
    let intent: EvmSendIntent
    let recordedAt: Date
    /// Transactions signed earlier at the same nonce for the same intent. They share the nonce with `hash`, so at most
    /// one of them all can be mined, and any of them may be the one that is.
    let earlierHashes: [String]

    var allHashes: [String] {
        [hash] + earlierHashes
    }
}

/// The sender's mined transaction count (`eth_getTransactionCount` at `latest`).
enum EvmNonceLookup: Equatable {
    case value(UInt64)
    case failed
}

/// The receipts of the recorded transactions, asked for after the nonce.
enum EvmReceiptLookup: Equatable {
    /// None of the recorded transactions has a receipt.
    case notFound
    /// The recorded transaction `hash` was mined; `succeeded` is its receipt status.
    case found(hash: String, succeeded: Bool)
    case failed
}

enum EvmPriorSendDecision: Equatable {
    /// Nothing is recorded: the send takes the next pending nonce.
    case noPriorSend
    /// The recorded send was mined and succeeded: it is reported once with its hash and cleared; this send stops.
    case priorSendSucceeded(hash: String)
    /// The recorded send was mined and reverted, so nothing moved: it is cleared and this send continues.
    case priorSendReverted
    /// No recorded transaction was mined, but another transaction used the nonce: cleared, and this send continues.
    case priorSendReplaced
    /// Still unresolved, and this send has the same intent: it is signed again at the recorded nonce, so at most one
    /// of the two can be mined.
    case replace(nonce: UInt64)
    /// Still unresolved, and this send has another intent: refused; the record stays.
    case refuseUnresolved
    /// The nonce or a receipt could not be read: refused; the record stays.
    case refuseLookupFailed

    /// The record is removed before anything else happens.
    var clearsRecord: Bool {
        switch self {
        case .priorSendSucceeded, .priorSendReverted, .priorSendReplaced:
            return true
        case .noPriorSend, .replace, .refuseUnresolved, .refuseLookupFailed:
            return false
        }
    }

    /// Nothing is signed or broadcast for this send.
    var stopsSend: Bool {
        switch self {
        case .priorSendSucceeded, .refuseUnresolved, .refuseLookupFailed:
            return true
        case .noPriorSend, .priorSendReverted, .priorSendReplaced, .replace:
            return false
        }
    }
}

enum EvmPendingSendGate {
    /// Decides what a new send from the record's sender on the record's chain may do.
    ///
    /// The nonce must be read before the receipts. Read the other way round, a transaction mined between the two reads
    /// would show no receipt and a used nonce, and would be taken for one that was replaced.
    static func decide(
        record: EvmPendingSendRecord?,
        intent: EvmSendIntent,
        latestNonce: EvmNonceLookup,
        receipt: EvmReceiptLookup
    ) -> EvmPriorSendDecision {
        guard let record else {
            return .noPriorSend
        }
        guard case let .value(mined) = latestNonce else {
            return .refuseLookupFailed
        }

        switch receipt {
        case .failed:
            return .refuseLookupFailed
        case let .found(hash, succeeded):
            return succeeded ? .priorSendSucceeded(hash: hash) : .priorSendReverted
        case .notFound:
            if mined > record.nonce {
                return .priorSendReplaced
            }
            return intent == record.intent ? .replace(nonce: record.nonce) : .refuseUnresolved
        }
    }
}
