import Foundation

/// A message about a transfer that the user must have read before the account
/// may pay again.
public struct TransferReceipt: Hashable, Sendable {
    public enum Message: String, Codable, Sendable {
        /// The network accepted the transfer; its hash was shown.
        case sent
        /// An earlier transfer reached the network.
        case reachedNetwork
        /// Nobody can tell any more whether an earlier transfer went through.
        case unverified
        /// An earlier transfer has not gone through. The next one takes its
        /// place on the network, so only one of the two can.
        case replaceable
    }

    public let chainID: ChainID
    public let hash: String
    public let message: Message

    public init(chainID: ChainID, hash: String, message: Message) {
        self.chainID = chainID
        self.hash = hash
        self.message = message
    }
}

/// Why a transfer was refused before signing: what became of the account's
/// earlier transfers. One account has at most one unresolved transfer on a
/// network, whatever it was and whichever wallet sent it.
public struct EarlierTransferNotice: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        /// It can still go through. Refused every time until that is settled.
        case mayStillLand
        /// The network could not be asked. Refused every time.
        case notChecked
        /// Told once: after this message was on the screen, the next attempt goes on.
        case told(TransferReceipt.Message)
    }

    public struct Entry: Hashable, Sendable {
        public let hash: String
        public let state: State

        public init(hash: String, state: State) {
            self.hash = hash
            self.state = state
        }
    }

    public let chainID: ChainID
    /// The earlier transfers, oldest first.
    public let entries: [Entry]

    public init(chainID: ChainID, entries: [Entry]) {
        self.chainID = chainID
        self.entries = entries
    }

    public var hashes: [String] { entries.map(\.hash) }

    /// What to acknowledge once this message was really on a visible screen.
    public var receipts: [TransferReceipt] {
        entries.compactMap { entry in
            guard case let .told(message) = entry.state else { return nil }
            return TransferReceipt(chainID: chainID, hash: entry.hash, message: message)
        }
    }

    /// The message without the hashes, one sentence group per state.
    public var summary: String {
        var states: [State] = []
        for entry in entries where !states.contains(entry.state) { states.append(entry.state) }
        return states.map { state in
            Self.text(state, several: entries.count { $0.state == state } > 1)
        }.joined(separator: "\n")
    }

    /// The whole message, every hash in full on its own line.
    public var message: String { ([summary] + hashes).joined(separator: "\n") }

    /// What a website may know. It names no transfer.
    public var websiteMessage: String {
        receipts.count == entries.count && entries.contains { $0.state == .told(.reachedNetwork) }
            ? "An earlier transaction from this account went through."
            : "An earlier transaction from this account is unresolved."
    }

    private static func text(_ state: State, several: Bool) -> String {
        switch state {
        case .mayStillLand:
            return several
                ? "Earlier transfers from this account may still go through, so this one was not sent. Wait a few minutes, then try again."
                : "An earlier transfer from this account may still go through, so this one was not sent. Wait a few minutes, then try again."
        case .notChecked:
            return several
                ? "Fearless couldn’t check earlier transfers from this account, so this one was not sent. Check your connection and try again."
                : "Fearless couldn’t check an earlier transfer from this account, so this one was not sent. Check your connection and try again."
        case .told(.sent), .told(.reachedNetwork):
            return several
                ? "Your earlier transfers reached the network, so this one was not sent. Check the balance before you send again."
                : "Your earlier transfer reached the network, so this one was not sent. Check the balance before you send again."
        case .told(.unverified):
            return several
                ? "Fearless could not confirm whether your earlier transfers went through, so this one was not sent. "
                    + "Check your balance and the transaction history before you confirm this transfer again."
                : "Fearless could not confirm whether your earlier transfer went through, so this one was not sent. "
                    + "Check your balance and the transaction history. If it did not go through, confirm this transfer again."
        case .told(.replaceable):
            return several
                ? "Your earlier transfers have not gone through yet, so this one was not sent. "
                    + "If you confirm again, this transfer takes their place: only one of them can go through."
                : "Your earlier transfer has not gone through yet, so this one was not sent. "
                    + "If you confirm again, this transfer takes its place: only one of the two can go through."
        }
    }
}

/// One time that a notice stopped a transfer. Each is a message of its own, so
/// that the same words count as read again only when they were shown again.
public struct EarlierTransferStop: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public let notice: EarlierTransferNotice

    public init(_ notice: EarlierTransferNotice) { self.notice = notice }

    /// Nil for any other error.
    public init?(_ error: Error) {
        guard case let .earlierTransfer(notice)? = error as? WalletError else { return nil }
        self.init(notice)
    }
}

/// The transactions of a website that the network accepted: every one whose
/// hash the user has not seen yet, and the last one.
public struct SubmittedTransfers: Equatable, Sendable {
    public private(set) var receipts: [TransferReceipt] = []
    private var read: Set<TransferReceipt> = []

    public init() {}

    public mutating func add(_ hash: String, on chain: ChainID) {
        receipts.removeAll(where: read.contains)
        read = []
        receipts.append(TransferReceipt(chainID: chain, hash: hash, message: .sent))
    }

    /// Their hashes were on a visible screen.
    public mutating func markRead(_ receipts: [TransferReceipt]) { read.formUnion(receipts) }
}
