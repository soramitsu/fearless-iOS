import Foundation
import WalletCore

/// The decisions about an account's earlier payments, without any I/O: a record
/// and the network's answers go in, a verdict comes out.
///
/// The rule they carry: one unresolved payment per account and network. The
/// next one is signed only after the earlier one is settled from the network,
/// or after the user was told once what is known about it. A missing answer is
/// never proof that nothing moved, and neither are two answers that may come
/// from different servers.
enum HoldRule {
    /// Whether the user knows what became of a payment. A record of 1.0.1 or
    /// 1.0.2 has no such mark (nil).
    enum Told: String, Codable {
        case nothing = "no"
        case sent, reachedNetwork, unverified, replaceable

        init(_ message: TransferReceipt.Message) {
            switch message {
            case .sent: self = .sent
            case .reachedNetwork: self = .reachedNetwork
            case .unverified: self = .unverified
            case .replaceable: self = .replaceable
            }
        }
    }

    enum Verdict: Equatable {
        /// Proven: no value left the account and none can. Forgotten without a word.
        case nothingMoved
        /// Still possible that it lands. Refused every time.
        case mayStillLand
        /// It reached the network. Told once.
        case reachedNetwork
        /// Nobody can tell any more. Told once.
        case unverified
        /// It may land, but only instead of the next payment. Told once.
        case replaceable
    }

    /// How long a payment without any trace may still turn up by itself, in seconds.
    enum Wait {
        /// Before the next payment may compete with it for the same slot.
        static let slot: TimeInterval = 600
        /// Before a payment that cannot be looked up any further is told as unverified.
        static let lookup: TimeInterval = 3600
        /// Before pools forget an EVM payment that waits behind an unused lower nonce.
        static let nonceGap: TimeInterval = 86400
        /// Before a payment whose own lookup keeps failing, or whose block never becomes final, is told as unverified.
        static let unreadable: TimeInterval = 86400
        /// How long a node keeps an unconfirmed Bitcoin transaction.
        static let bitcoinPool: TimeInterval = 14 * 86400
        /// How long every public Solana node keeps the history that makes "not found" an answer.
        static let solanaHistory: TimeInterval = 21600
        /// Room for this Mac's clock against the network's where a signed expiry is a time.
        static let clock: TimeInterval = 60
        /// The longest life of a TON message that this app signs.
        static let tonLife: TimeInterval = 300
    }

    /// Whether a record stops the account's next payment.
    static func holds(_ status: ActivityStatus, told: Told?) -> Bool {
        switch (status, told) {
        case (.failed, _): false
        // An older version settled it. It was never asked to tell.
        case (.success, nil): false
        case (_, .sent), (_, .reachedNetwork), (_, .unverified): false
        case (.pending, nil), (_, .nothing), (_, .replaceable): true
        }
    }

    /// Whether a Bitcoin payment's coins are kept for it and its bytes offered to the
    /// network again. Not once the user read that another payment can take its place, or
    /// that nobody can tell what became of it: the user may have paid again since then.
    static func reserves(_ status: ActivityStatus, told: Told?) -> Bool {
        status == .pending && told != .replaceable && told != .unverified
    }

    /// EVM addresses differ in the case of their letters. An Iroha account gets another address when its ledger moves to
    /// data model 5, and a payment recorded under the earlier one still belongs to it.
    static func sameAccount(_ left: String, _ right: String) -> Bool {
        left == right || (left.hasPrefix("0x") && left.lowercased() == right.lowercased())
            || IrohaConnectNetwork.sameAccount(left, right)
    }

    /// True once a record is `limit` seconds old. One from the near future is
    /// young, since this Mac's clock was set back. One from further ahead or
    /// without a usable date counts as old: a wrong clock must not lock an account.
    static func aged(_ age: TimeInterval, _ limit: TimeInterval) -> Bool {
        !(abs(age) < limit)
    }

    /// A lookup that failed is no answer. It refuses the next payment, but not
    /// for good: the next one uses the same network, so only this record is unreadable.
    static func unreadable(age: TimeInterval) -> Verdict {
        aged(age, Wait.unreadable) ? .unverified : .mayStillLand
    }

    // MARK: EVM

    enum EVMReceipt: Equatable {
        case none
        case succeeded
        /// Reverted. Only a finalized block proves that it stays that way.
        case reverted(finalized: Bool)
    }

    enum EVMRival: Equatable {
        case none
        case landed(finalized: Bool)
    }

    /// `latest` is the account's transaction count and was read before the
    /// receipt. A used nonce without a receipt proves nothing: the count and
    /// the receipt may come from different servers, and nodes prune receipts.
    /// `rival` is the receipt of another recorded payment at the same nonce.
    /// A reverted one used the nonce as well.
    static func evm(nonce: UInt64?, latest: UInt64?, pooled: UInt64?, receipt: EVMReceipt,
                    rival: EVMRival, age: TimeInterval) -> Verdict {
        switch (receipt, rival) {
        case (.succeeded, _): return .reachedNetwork
        case (.reverted(finalized: true), _), (.none, .landed(finalized: true)): return .nothingMoved
        case (.reverted(finalized: false), _), (.none, .landed(finalized: false)): return unreadable(age: age)
        case (.none, .none): break
        }
        guard let nonce, let latest else { return aged(age, Wait.lookup) ? .unverified : .mayStillLand }
        if latest > nonce { return .unverified }
        if latest < nonce { return aged(age, Wait.nonceGap) ? .unverified : .mayStillLand }
        // The nonce is unused. A payment signed at this same nonce excludes the earlier one.
        if let pooled, pooled <= nonce { return .replaceable }
        return aged(age, Wait.slot) ? .replaceable : .mayStillLand
    }

    // MARK: Substrate

    enum EraSearch: Equatable {
        case succeeded, failed
        /// Every finalized block of the era was read without a match.
        case absent
        case unread
    }

    /// `head` is a finalized block's height and `nonce` the account's nonce in
    /// that same block's state (nil when the sender is unknown).
    static func substrate(recorded: UInt32, birth: UInt64, period: UInt64, head: UInt64,
                          nonce: UInt64?, search: EraSearch) -> Verdict {
        switch search {
        case .succeeded: return .reachedNetwork
        case .failed: return .nothingMoved
        case .absent, .unread: break
        }
        if let nonce, nonce > UInt64(recorded) { return .unverified }
        let (end, overflow) = birth.addingReportingOverflow(period)
        guard overflow || head >= end else { return .mayStillLand }
        // A nonce at zero or below the recorded one can mean that the account was
        // removed at the existential deposit after the payment.
        guard !overflow, let nonce, nonce > 0, nonce == UInt64(recorded) else { return .unverified }
        return .nothingMoved
    }

    // MARK: Solana

    /// One host's answer. Height and status come from the same state: the
    /// status is not older than the finalized slot that gave the height.
    enum SolanaAnswer: Equatable {
        case unavailable
        case succeeded
        case failed(finalized: Bool)
        case processing
        case absent(height: UInt64, hasHistory: Bool)
    }

    static func solana(lastValidBlockHeight: UInt64?, answers: [SolanaAnswer], age: TimeInterval) -> Verdict {
        if answers.contains(.succeeded) { return .reachedNetwork }
        if answers.contains(.failed(finalized: true)) { return .nothingMoved }
        // A host that never gets beyond this answer must not hold the account for good.
        if answers.contains(.processing) || answers.contains(.failed(finalized: false)) { return unreadable(age: age) }
        let absent = answers.compactMap { answer -> (height: UInt64, hasHistory: Bool)? in
            guard case let .absent(height, hasHistory) = answer else { return nil }
            return (height, hasHistory)
        }
        guard let last = lastValidBlockHeight else { return aged(age, Wait.lookup) ? .unverified : .mayStillLand }
        let expired = absent.filter { $0.height > last }
        // A host that has not reached the last valid height yet still accepts the payment.
        guard expired.count == absent.count else { return aged(age, Wait.lookup) ? .unverified : .mayStillLand }
        if expired.filter(\.hasHistory).count >= 2, !aged(age, Wait.solanaHistory) { return .nothingMoved }
        // It cannot land any more. Without a second host's history nobody can tell whether it did.
        if !expired.isEmpty, expired.count == answers.count { return .unverified }
        return aged(age, Wait.lookup) ? .unverified : .mayStillLand
    }

    // MARK: Bitcoin

    enum BitcoinAnswer: Equatable {
        /// An indexer lists it, confirmed or not.
        case listed
        /// Every indexer answered that it does not know the transaction.
        case unlisted
        /// Another transaction spends one of its coins.
        case rival(confirmed: Bool)
    }

    /// Only a confirmed competing spend proves that the payment is dead. A
    /// payment that spends one of the same coins excludes it, if it has any on record.
    static func bitcoin(_ answer: BitcoinAnswer, hasInputs: Bool, age: TimeInterval) -> Verdict {
        switch answer {
        case .listed: .reachedNetwork
        case .rival(confirmed: true): .nothingMoved
        case .rival(confirmed: false): aged(age, Wait.bitcoinPool) ? .unverified : .mayStillLand
        case .unlisted:
            if hasInputs { aged(age, Wait.slot) ? .replaceable : .mayStillLand }
            else { aged(age, Wait.lookup) ? .unverified : .mayStillLand }
        }
    }

    /// Whether the next payment really excludes an earlier one told as replaceable.
    /// Without a common coin both could confirm: the wallet has none of its coins any more.
    static func bitcoinShared(_ shares: Bool, age: TimeInterval) -> Verdict {
        if shares { return .replaceable }
        return aged(age, Wait.lookup) ? .unverified : .mayStillLand
    }

    /// Whether a payment that the user knows as sent stops the account again:
    /// no indexer knows it, none takes it back, and every pool has dropped it.
    static func bitcoinForgotten(told: Told?, age: TimeInterval) -> Bool {
        (told == .sent || told == .reachedNetwork) && aged(age, Wait.bitcoinPool)
    }

    // MARK: TON

    enum TonTrace: Equatable {
        case none
        /// The wallet sent the value and it was not returned.
        case delivered
        /// The recipient returned the value.
        case returned
        /// The wallet's own transaction failed. That can leave the sequence
        /// number unused, and then the message can be run again until it expires.
        case walletFailed
    }

    /// `current` is the wallet's next sequence number. A payment without a trace
    /// is never proven dead: the server that answers can lag behind the one that
    /// has it. It is told once when its number is used or its time is over.
    /// `rival` is the trace of another recorded payment with its number. One that
    /// the wallet sent used that number. One that failed proves nothing: the
    /// number can have been used by this payment, which the index shows later.
    static func ton(sequence: UInt32?, signed: TimeInterval, expires: UInt64, now: TimeInterval, current: UInt32?,
                    trace: TonTrace, rival: TonTrace) -> Verdict {
        switch (trace, rival) {
        case (.delivered, _): return .reachedNetwork
        case (.returned, _), (_, .delivered), (_, .returned): return .nothingMoved
        case (.none, _), (.walletFailed, _): break
        }
        if let sequence, let current, current > sequence { return .unverified }
        // A website can have asked for an expiry years ahead, and a clock that was set back would never reach it.
        let end = min(Double(expires), signed + Wait.tonLife) + Wait.clock
        return now >= signed && now <= end ? .mayStillLand : .unverified
    }

    // MARK: Iroha

    enum IrohaAnswer: Equatable {
        case applied, rejected
        /// Known only to a queue or a cache, or not at all.
        case unsettled
    }

    static func iroha(_ answer: IrohaAnswer, expires: UInt64, now: TimeInterval, age: TimeInterval) -> Verdict {
        switch answer {
        case .applied: .reachedNetwork
        case .rejected: .nothingMoved
        // Without an answer from the ledger's state its expiry proves nothing.
        case .unsettled: now > Double(expires) + Wait.clock || aged(age, Wait.lookup) ? .unverified : .mayStillLand
        }
    }
}

/// What a node's refusal of signed bytes means. Only a clear refusal by the
/// one node that ever received them proves that they were never accepted.
enum SubmissionRefusal {
    enum Meaning: Equatable { case accepted, refused, unknown }

    static func evm(_ message: String, hash: String) -> Meaning {
        let text = message.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let known = ["already known", "known transaction", "already imported"]
        if text == hash.lowercased() || known.contains(text) ||
            known.contains(where: { text == $0 + ": " + hash.lowercased() || text == $0 + " " + hash.lowercased() }) {
            return .accepted
        }
        // Each of these can also follow from this node already holding the same bytes.
        let doubtful = known + ["already exists", "nonce too low", "timeout", "timed out"]
        guard !doubtful.contains(where: text.contains) else { return .unknown }
        let refusals = ["insufficient funds", "intrinsic gas too low", "gas limit", "underpriced", "fee cap",
                        "max fee per gas", "max priority fee", "tip higher", "exceeds the configured cap",
                        "invalid sender", "invalid chain", "chain id", "nonce too high", "oversized data",
                        "negative value", "gas uint64 overflow", "txpool is full", "transaction pool is full",
                        "execution reverted"]
        return refusals.contains(where: text.contains) ? .refused : .unknown
    }

    /// `author_submitAndWatchExtrinsic` answers with the pool's error codes.
    static func substrate(code: Int?, message: String) -> Meaning {
        let text = message.lowercased()
        switch code {
        case -32601, -32602: return .refused
        // "Stale" means that the nonce is used, which this payment itself can have done.
        case 1010: return text.contains("stale") || text.contains("outdated") ? .unknown : .refused
        case 1011, 1014: return .refused
        // 1012: banned after an earlier submission. 1013: already in the pool.
        default: return .unknown
        }
    }

    static func solana(code: Int?, message: String) -> Meaning {
        guard code == -32002 || code == -32003 else { return .unknown }
        return message.localizedCaseInsensitiveContains("already been processed") ? .accepted : .refused
    }

    /// One Esplora endpoint's answer to a posted transaction.
    static func bitcoin(status: Int, body: String) -> Meaning {
        guard (400 ..< 500).contains(status), ![404, 408, 425, 429].contains(status) else { return .unknown }
        let text = body.lowercased()
        // "Missing or spent" is also the answer once the payment itself is confirmed.
        let doubtful = ["already", "same-nonwitness-data-in-mempool", "missingorspent", "missing-or-spent"]
        return doubtful.contains(where: text.contains) ? .unknown : .refused
    }
}
