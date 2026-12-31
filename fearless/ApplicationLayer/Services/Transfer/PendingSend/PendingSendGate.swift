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
    /// When `hash` was signed: a copy signed again sets it anew, a cancel does not.
    let recordedAt: Date
    /// Transactions signed earlier at the same nonce for the same intent. They share the nonce with `hash`, so at most
    /// one of them all can be mined, and any of them may be the one that is.
    let earlierHashes: [String]
    /// Cancels the person signed at the same nonce: 0-value transactions from the sender to itself with no data. At
    /// most one of every recorded hash can be mined; when it is a cancel, the transfer was not made. Records written
    /// before cancels existed have none, and a record without one is written exactly as those were.
    let cancelHashes: [String]

    init(
        hash: String,
        nonce: UInt64,
        intent: EvmSendIntent,
        recordedAt: Date,
        earlierHashes: [String],
        cancelHashes: [String] = []
    ) {
        self.hash = hash
        self.nonce = nonce
        self.intent = intent
        self.recordedAt = recordedAt
        self.earlierHashes = earlierHashes
        self.cancelHashes = cancelHashes
    }

    /// Every transaction recorded at the nonce: the transfer's copies, then the cancels.
    var allHashes: [String] {
        transferHashes + cancelHashes
    }

    /// The copies of the transfer itself.
    var transferHashes: [String] {
        [hash] + earlierHashes
    }

    /// The record with `cancelHash` added to its cancels; unchanged when the hash is recorded already.
    func addingCancel(_ cancelHash: String) -> EvmPendingSendRecord {
        guard !allHashes.contains(cancelHash) else {
            return self
        }
        return EvmPendingSendRecord(
            hash: hash,
            nonce: nonce,
            intent: intent,
            recordedAt: recordedAt,
            earlierHashes: earlierHashes,
            cancelHashes: cancelHashes + [cancelHash]
        )
    }

    private enum CodingKeys: String, CodingKey {
        case hash, nonce, intent, recordedAt, earlierHashes, cancelHashes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hash = try container.decode(String.self, forKey: .hash)
        nonce = try container.decode(UInt64.self, forKey: .nonce)
        intent = try container.decode(EvmSendIntent.self, forKey: .intent)
        recordedAt = try container.decode(Date.self, forKey: .recordedAt)
        earlierHashes = try container.decode([String].self, forKey: .earlierHashes)
        cancelHashes = try container.decodeIfPresent([String].self, forKey: .cancelHashes) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hash, forKey: .hash)
        try container.encode(nonce, forKey: .nonce)
        try container.encode(intent, forKey: .intent)
        try container.encode(recordedAt, forKey: .recordedAt)
        try container.encode(earlierHashes, forKey: .earlierHashes)
        if !cancelHashes.isEmpty {
            try container.encode(cancelHashes, forKey: .cancelHashes)
        }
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
    /// The recorded send was mined and succeeded: this send stops and says so with its hash. The record stays until the
    /// user has seen that.
    case priorSendSucceeded(hash: String)
    /// The recorded send was mined and reverted, so nothing moved: it is cleared and this send continues.
    case priorSendReverted
    /// The nonce is used and no recorded transaction shows a receipt. Another transaction may have used it, but the
    /// node asked for the receipt may also be behind the one that gave the nonce, or may have pruned it: whether the
    /// funds moved is unknown. Or a nonce before the recorded one is still unused after `EvmPendingSendGate.nonceGapHold`.
    /// This send stops and says so with the recorded hash. The record stays until the user has seen that.
    case priorSendUnverified(hash: String)
    /// Still unresolved, and this send has the same intent: it is signed again at the recorded nonce, so at most one
    /// of the two can be mined.
    case replace(nonce: UInt64)
    /// Still unresolved, and this send has another intent: refused; the record stays.
    case refuseUnresolved
    /// A recorded cancel of the send was mined and succeeded, so the transfer was not made: this send stops and says so
    /// with the cancel's hash. The record stays until the user has seen that.
    case priorSendCancelled(hash: String)
    /// Still unresolved, and a cancel is recorded: refused whatever this send's intent, so the transfer the person
    /// cancelled is never signed again; the record stays.
    case refuseCancelPending
    /// The nonce or a receipt could not be read: refused; the record stays.
    case refuseLookupFailed

    /// The record is removed before anything else happens: nothing it holds moved the funds, or can any more.
    var clearsRecord: Bool {
        switch self {
        case .priorSendReverted:
            return true
        case .noPriorSend, .replace, .refuseUnresolved, .refuseCancelPending, .refuseLookupFailed,
             .priorSendSucceeded, .priorSendUnverified, .priorSendCancelled:
            return false
        }
    }

    /// Nothing is signed or broadcast for this send.
    var stopsSend: Bool {
        switch self {
        case .priorSendSucceeded, .priorSendUnverified, .priorSendCancelled, .refuseUnresolved, .refuseCancelPending,
             .refuseLookupFailed:
            return true
        case .noPriorSend, .priorSendReverted, .replace:
            return false
        }
    }
}

enum EvmPendingSendGate {
    /// How long a send is held whose nonce comes after an unused one. New sends take the nonce after those of the
    /// waiting transactions, another app's included. When one of those is dropped, neither the send nor its cancel can
    /// be mined until something fills the gap, which may be never. Nodes keep such a transaction for hours (geth 3,
    /// Besu 13); while one has it, a new payment could fill the gap and let the old one be mined too.
    static let nonceGapHold: TimeInterval = 24 * 60 * 60

    /// Whether the record's nonce can no longer be waited for: it was used, or it still comes after an unused one a day
    /// after its last copy was signed. A clock that is off by more than a day either way can't tell how much is left.
    static func nonceIsSpent(record: EvmPendingSendRecord, mined: UInt64, now: Date) -> Bool {
        mined > record.nonce ||
            (mined < record.nonce && abs(now.timeIntervalSince(record.recordedAt)) >= nonceGapHold)
    }

    /// Decides what a new send from the record's sender on the record's chain may do.
    ///
    /// The nonce must be read before the receipts. Read the other way round, a transaction mined between the two reads
    /// would show no receipt and a used nonce, and its outcome would be told as unknown.
    static func decide(
        record: EvmPendingSendRecord?,
        intent: EvmSendIntent,
        latestNonce: EvmNonceLookup,
        receipt: EvmReceiptLookup,
        now: Date = Date()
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
            guard succeeded else {
                return .priorSendReverted
            }
            if record.cancelHashes.contains(hash) {
                return .priorSendCancelled(hash: hash)
            }
            return .priorSendSucceeded(hash: hash)
        case .notFound:
            if nonceIsSpent(record: record, mined: mined, now: now) {
                return .priorSendUnverified(hash: record.hash)
            }
            if !record.cancelHashes.isEmpty {
                return .refuseCancelPending
            }
            return intent == record.intent ? .replace(nonce: record.nonce) : .refuseUnresolved
        }
    }
}
