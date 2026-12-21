import Foundation

/// Keeps, per sending account and chain, the one send whose outcome the wallet has not learned, or the user has not
/// seen, yet.
///
/// Like `ReviewedCrossChainSubmissionJournal` it writes to `UserDefaults`, so a send interrupted by a crash or a kill
/// between the broadcast and the node's reply is still known on the next launch, and it holds public data only:
/// hashes, nonces, addresses and amounts, never a key.
final class PendingSendJournal<Record: Codable & Equatable> {
    /// After a day an unreadable journal no longer hides a send that could still land.
    static var unreadableWindow: TimeInterval {
        24 * 60 * 60
    }

    private let key: String
    private let userDefaults: UserDefaults

    init(key: String, userDefaults: UserDefaults = .standard) {
        self.key = key
        self.userDefaults = userDefaults
    }

    /// The scope's record. Throws while the journal cannot be read, because the record of this scope may be among
    /// the unreadable ones.
    func record(for scope: String, now: Date = Date()) throws -> Record? {
        try pendingSendJournalLock.withLock {
            try loadLocked(now: now)[scope]
        }
    }

    /// Every record whose scope `matching` accepts, by scope. Throws like `record(for:)`.
    func records(now: Date = Date(), where matching: (String) -> Bool) throws -> [String: Record] {
        try pendingSendJournalLock.withLock {
            try loadLocked(now: now).filter { matching($0.key) }
        }
    }

    /// Writes the scope's record and reads it back. Nothing may be broadcast unless this returns.
    func save(_ record: Record, for scope: String, now: Date = Date()) throws {
        try pendingSendJournalLock.withLock {
            var records = try loadLocked(now: now)
            records[scope] = record
            try storeLocked(records)
        }
    }

    /// Removes the scope's record when `matching` accepts it; a newer record of the scope stays. Match on the hash:
    /// a stored date comes back rounded, so a record read back is not `==` to the one that was saved.
    func remove(scope: String, now: Date = Date(), where matching: (Record) -> Bool = { _ in true }) {
        pendingSendJournalLock.withLock {
            guard var records = try? loadLocked(now: now), let record = records[scope], matching(record) else {
                return
            }
            records.removeValue(forKey: scope)
            try? storeLocked(records)
        }
    }

    /// Removes the records `matching` accepts, whatever their scope.
    func removeAll(now: Date = Date(), where matching: (Record) -> Bool) {
        pendingSendJournalLock.withLock {
            guard let records = try? loadLocked(now: now) else {
                return
            }
            let kept = records.filter { !matching($0.value) }
            if kept.count < records.count {
                try? storeLocked(kept)
            }
        }
    }

    private var unreadableKey: String {
        key + ".unreadable"
    }

    private var unreadableSinceKey: String {
        key + ".unreadable_since"
    }

    private func loadLocked(now: Date) throws -> [String: Record] {
        try checkUnreadableLocked(now: now)
        guard let data = userDefaults.data(forKey: key) else {
            return [:]
        }
        do {
            return try Self.decoder.decode([String: Record].self, from: data)
        } catch {
            // Only this class writes the key. Keep the damaged bytes aside and remember when they were found.
            userDefaults.set(data, forKey: unreadableKey)
            userDefaults.set(now, forKey: unreadableSinceKey)
            userDefaults.removeObject(forKey: key)
            throw PendingSendError.priorSendCheckFailed
        }
    }

    /// Damaged records may hide a send that is still on its way, so nothing new is sent from any account until one
    /// window has passed since they were found.
    private func checkUnreadableLocked(now: Date) throws {
        guard userDefaults.data(forKey: unreadableKey) != nil else {
            return
        }
        guard let since = userDefaults.object(forKey: unreadableSinceKey) as? Date, since <= now else {
            // Set aside without a time, or the clock went back: the window starts now.
            userDefaults.set(now, forKey: unreadableSinceKey)
            throw PendingSendError.priorSendCheckFailed
        }
        guard now.timeIntervalSince(since) >= Self.unreadableWindow else {
            throw PendingSendError.priorSendCheckFailed
        }
        userDefaults.removeObject(forKey: unreadableKey)
        userDefaults.removeObject(forKey: unreadableSinceKey)
    }

    private func storeLocked(_ records: [String: Record]) throws {
        guard !records.isEmpty else {
            userDefaults.removeObject(forKey: key)
            return
        }
        let data = try Self.encoder.encode(records)
        userDefaults.set(data, forKey: key)
        guard userDefaults.data(forKey: key) == data else {
            throw PendingSendError.recordUnavailable
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

/// One lock for every journal: two instances may share a key.
private let pendingSendJournalLock = NSLock()

enum PendingSendJournals {
    static let evmKey = "evm.pending_send_journal.v1"

    /// Per (chain, sender) EVM sends, shared by transfers, NFT transfers and WalletConnect transactions.
    static let evm = PendingSendJournal<EvmPendingSendRecord>(key: evmKey)

    /// The scope of an EVM sender on an EVM chain. The chain is the decimal chain id whatever form the catalog uses.
    static func evmScope(chainId: String, sender: String) -> String {
        let trimmed = chainId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let decimal: String
        if trimmed.hasPrefix("0x"), let value = UInt64(trimmed.dropFirst(2), radix: 16) {
            decimal = String(value)
        } else if let value = UInt64(trimmed) {
            decimal = String(value)
        } else {
            decimal = trimmed
        }
        let address = sender.lowercased()
        return "evm:\(decimal):" + (address.hasPrefix("0x") ? address : "0x" + address)
    }
}

/// What the user has seen about the extrinsics and EVM transactions the app sent.
///
/// The gates keep the record of a send that went through, or may have, until a screen has shown what became of it: the
/// receipt, or the sheet that stops a later send. A result that no screen showed is told before the next send, which
/// stops once; it is never followed by a silent second payment.
enum PendingSendReceipts {
    /// The user has seen the result of the send `hash`; its record goes. A hash no record holds changes nothing.
    static func seen(
        hash: String,
        substrate: PendingSendJournal<SubstratePendingSendRecord> = PendingSendJournals.substrate,
        evm: PendingSendJournal<EvmPendingSendRecord> = PendingSendJournals.evm,
        now: Date = Date()
    ) {
        let hash = hash.lowercased()
        substrate.removeAll(now: now) { $0.hash.lowercased() == hash }
        evm.removeAll(now: now) { $0.allHashes.contains { $0.lowercased() == hash } }
    }

    /// A finalized block holds the extrinsic `hash`, and its runtime rejected it. It moved nothing and can never be
    /// included again, so its record goes whether or not a screen shows the failure: the next send must not hear that
    /// it went through.
    static func failedOnChain(hash: String) {
        seen(hash: hash)
    }
}
