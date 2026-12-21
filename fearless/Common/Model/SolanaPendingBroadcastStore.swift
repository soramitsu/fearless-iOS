import Foundation

/// A signed Solana transaction the wallet handed to the cluster. While it exists the wallet
/// signs nothing new for this account and network, in any wallet: a retry after a lost reply
/// would otherwise sign a second transaction with a fresh blockhash, and both could land. A
/// Solana transaction using a recent blockhash needs independent expiry evidence from that signed hash and
/// fresh finalized observations; the stored height alone cannot establish that outcome.
/// An unreadable or unbound record cannot establish it either. It holds the signed transaction (public
/// once broadcast) and never key material.
struct SolanaPendingBroadcast: Codable, Equatable {
    let walletId: String
    let chainId: String
    let signature: String
    let transactionBase64: String
    let lastValidBlockHeight: Int64
    let createdAt: Date
    /// The user has seen that the transfer was sent (a node accepted it) before it was confirmed.
    var reportedAsSent: Bool
    /// Missing on historical records. Never infer it from the currently selected endpoint.
    let genesisHash: String?
    /// Untrusted lookup hint from the original quote. A fresh finalized block must match
    /// the blockhash covered by the transaction signature before it can prove expiry.
    let blockhashContextSlot: Int64?

    init(
        walletId: String,
        chainId: String,
        signature: String,
        transactionBase64: String,
        lastValidBlockHeight: Int64,
        createdAt: Date,
        reportedAsSent: Bool,
        genesisHash: String? = nil,
        blockhashContextSlot: Int64? = nil
    ) {
        self.walletId = walletId
        self.chainId = chainId
        self.signature = signature
        self.transactionBase64 = transactionBase64
        self.lastValidBlockHeight = lastValidBlockHeight
        self.createdAt = createdAt
        self.reportedAsSent = reportedAsSent
        self.genesisHash = genesisHash
        self.blockhashContextSlot = blockhashContextSlot
    }

    /// The wallet and network it is filed under. Its account is the fee payer of the signed bytes.
    var scope: SolanaPendingBroadcastScope {
        SolanaPendingBroadcastScope(walletId: walletId, chainId: chainId)
    }

    /// The account that signs first and pays, read from the signed bytes.
    var payer: String? {
        Self.payer(ofTransaction: transactionBase64)
    }

    static func payer(ofTransaction base64: String) -> String? {
        try? SolanaTransactionSigner.parseSerializedTransaction(base64: base64).accountKeys.first
    }

    /// The height is not covered by the signature. This only rejects impossible values;
    /// a positive stored height is not independently proven expiry information.
    func validatedTransaction(for scope: SolanaPendingBroadcastScope) throws -> ParsedSolanaTransaction {
        guard self.scope == scope, lastValidBlockHeight >= 0 else {
            throw SolanaPendingBroadcastStoreError.invalidRecord
        }
        return try SolanaTransactionSigner.verifySerializedTransaction(
            base64: transactionBase64, expectedSignature: signature
        )
    }
}

/// One wallet on one Solana network; chain aliases resolve to the same scope. It says where a
/// record is filed. What a record holds is its account, in every wallet that has it.
struct SolanaPendingBroadcastScope: Hashable {
    let walletId: String
    let chainId: String

    init(walletId: String, chainId: String) {
        self.walletId = walletId
        self.chainId = UniversalWalletChainAccountSupport.canonicalChainId(for: chainId).lowercased()
    }
}

enum SolanaPendingBroadcastReadState: Equatable {
    case absent
    case pending(SolanaPendingBroadcast)
    case unreadable
}

/// The exact bytes read or admitted by one operation. Comparing these bytes preserves
/// metadata changes and unknown historical fields, even when the signature is unchanged.
struct SolanaPendingBroadcastSnapshot {
    let record: SolanaPendingBroadcast
    fileprivate let bytes: Data
    fileprivate let revision: String
}

protocol SolanaPendingBroadcastStoring: AnyObject {
    /// Payment admission must distinguish an absent record from preserved unreadable data.
    func readState(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcastReadState
    func pending(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcast?
    func save(_ record: SolanaPendingBroadcast, for scope: SolanaPendingBroadcastScope) throws
    func snapshot(for scope: SolanaPendingBroadcastScope) throws -> SolanaPendingBroadcastSnapshot?
    /// Every payment that holds `payer` on the scope's network: the one filed under the scope, then
    /// the ones other wallets filed for the same account, oldest first. Each stays where it is.
    func heldSnapshots(for scope: SolanaPendingBroadcastScope, payer: String) throws -> [SolanaPendingBroadcastSnapshot]
    /// Refuses while any payment holds the record's account.
    func admit(
        _ record: SolanaPendingBroadcast, for scope: SolanaPendingBroadcastScope
    ) throws -> SolanaPendingBroadcastSnapshot
    func markReported(
        _ expected: SolanaPendingBroadcastSnapshot, for scope: SolanaPendingBroadcastScope
    ) throws -> Bool
    func clear(_ expected: SolanaPendingBroadcastSnapshot, for scope: SolanaPendingBroadcastScope) -> Bool
    /// Synchronous convenience only. Asynchronous owners must clear their exact snapshot.
    func clear(signature: String, for scope: SolanaPendingBroadcastScope)
}

extension SolanaPendingBroadcastStoring {
    /// Legacy/injected stores cannot silently claim atomic admission or update support.
    func snapshot(for scope: SolanaPendingBroadcastScope) throws -> SolanaPendingBroadcastSnapshot? {
        guard readState(for: scope) == .absent else { throw SolanaPendingBroadcastStoreError.unreadableRecord }
        return nil
    }

    func heldSnapshots(
        for scope: SolanaPendingBroadcastScope, payer _: String
    ) throws -> [SolanaPendingBroadcastSnapshot] {
        try snapshot(for: scope).map { [$0] } ?? []
    }

    func admit(
        _: SolanaPendingBroadcast, for _: SolanaPendingBroadcastScope
    ) throws -> SolanaPendingBroadcastSnapshot {
        throw SolanaPendingBroadcastStoreError.notPersisted
    }

    func markReported(_: SolanaPendingBroadcastSnapshot, for _: SolanaPendingBroadcastScope) throws -> Bool {
        false
    }

    func clear(_: SolanaPendingBroadcastSnapshot, for _: SolanaPendingBroadcastScope) -> Bool {
        false
    }

    func readState(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcastReadState {
        pending(for: scope).map(SolanaPendingBroadcastReadState.pending) ?? .absent
    }
}

enum SolanaPendingBroadcastStoreError: Error, Equatable {
    case notPersisted
    case unreadableRecord
    case invalidRecord
    case existingRecord
    case submissionInProgress
}

/// A synchronized app-private journal retains authority independently of the preference cache.
/// Historical preferences remain readable and byte-preserved; they are copied into the journal
/// before they can authorize output or a new payment. Uncertain/corrupt storage fails closed.
final class SolanaPendingBroadcastStore: SolanaPendingBroadcastStoring {
    static let shared = SolanaPendingBroadcastStore(
        userDefaults: .standard, logger: Logger.shared,
        journalFactory: { try SolanaPendingBroadcastJournal.applicationSupport() }
    )

    private static let keyPrefix = "solana.pending_broadcast"
    private static let unreadableKeyPrefix = "solana.pending_broadcast.unreadable"
    private let userDefaults: UserDefaults
    private let logger: LoggerProtocol?
    private let journalFactory: () throws -> SolanaPendingBroadcastJournal
    private let journalLock = NSLock()
    private var cachedJournal: SolanaPendingBroadcastJournal?
    private var openingJournal = false

    init(
        userDefaults: UserDefaults,
        logger: LoggerProtocol? = Logger.shared,
        journal: SolanaPendingBroadcastJournal
    ) {
        self.userDefaults = userDefaults
        self.logger = logger
        journalFactory = { journal }
        cachedJournal = journal
    }

    init(
        userDefaults: UserDefaults,
        logger: LoggerProtocol?,
        journalFactory: @escaping () throws -> SolanaPendingBroadcastJournal
    ) {
        self.userDefaults = userDefaults
        self.logger = logger
        self.journalFactory = journalFactory
    }

    /// Keep only successful acquisition. Protected-data or filesystem unavailability can
    /// recover later without restarting the wallet. No store lock spans filesystem work.
    private func acquireJournal() throws -> SolanaPendingBroadcastJournal {
        journalLock.lock()
        if let cachedJournal {
            journalLock.unlock()
            return cachedJournal
        }
        guard !openingJournal else {
            journalLock.unlock()
            throw SolanaPendingBroadcastStoreError.notPersisted
        }
        openingJournal = true
        journalLock.unlock()
        defer {
            journalLock.lock(); openingJournal = false; journalLock.unlock()
        }
        let journal = try journalFactory()
        journalLock.lock(); cachedJournal = journal; journalLock.unlock()
        return journal
    }

    func pending(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcast? {
        guard case let .pending(record) = readState(for: scope) else { return nil }
        return record
    }

    func readState(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcastReadState {
        do {
            return try snapshot(for: scope).map { .pending($0.record) } ?? .absent
        } catch { return .unreadable }
    }

    func snapshot(for scope: SolanaPendingBroadcastScope) throws -> SolanaPendingBroadcastSnapshot? {
        try acquireJournal().withState(for: scope) { state in
            try snapshotLocked(for: scope, state: state)
        }
    }

    func heldSnapshots(
        for scope: SolanaPendingBroadcastScope, payer: String
    ) throws -> [SolanaPendingBroadcastSnapshot] {
        try acquireJournal().withSession { session in
            let own = try snapshotLocked(for: scope, state: session.state(for: scope))
            return try (own.map { [$0] } ?? []) + heldByOtherWallets(than: scope, payer: payer, session: session)
        }
    }

    /// Which account a record belongs to is read from its signed bytes, before its history is
    /// opened, so a wallet with another account is neither read as a hold nor touched. A record
    /// of this account that can't be read holds it like one filed under this wallet does. One whose
    /// bytes name no account holds only the wallet it is filed under.
    private func heldByOtherWallets(
        than scope: SolanaPendingBroadcastScope,
        payer: String,
        session: SolanaPendingBroadcastJournal.Session
    ) throws -> [SolanaPendingBroadcastSnapshot] {
        try Set(session.scopes(on: scope.chainId) + preferenceScopes(on: scope.chainId))
            .subtracting([scope])
            .filter { try retainedValues(for: $0, session: session).contains { Self.payer(of: $0) == payer } }
            .sorted { $0.walletId < $1.walletId }
            .compactMap { try snapshotLocked(for: $0, state: session.state(for: $0)) }
            .filter { $0.record.payer == payer }
            .sorted { $0.record.createdAt < $1.record.createdAt }
    }

    private func retainedValues(
        for scope: SolanaPendingBroadcastScope,
        session: SolanaPendingBroadcastJournal.Session
    ) throws -> [Data] {
        let preferences = [Self.key(for: scope), Self.archiveKey(for: scope)].compactMap(userDefaults.data(forKey:))
        return try preferences + session.retainedValues(for: scope)
    }

    /// Wallets whose record an earlier version left in the preferences alone.
    private func preferenceScopes(on chainId: String) -> [SolanaPendingBroadcastScope] {
        let suffix = ":" + chainId
        return userDefaults.dictionaryRepresentation().keys.compactMap { key in
            guard key.hasSuffix(suffix),
                  let prefix = [Self.keyPrefix + ":", Self.unreadableKeyPrefix + ":"].first(where: key.hasPrefix),
                  key.count > prefix.count + suffix.count else { return nil }
            return SolanaPendingBroadcastScope(
                walletId: String(key.dropFirst(prefix.count).dropLast(suffix.count)), chainId: chainId
            )
        }
    }

    /// The account that pays, whatever else of the record is damaged.
    private static func payer(of value: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: value) as? [String: Any],
              let transaction = object["transactionBase64"] as? String else { return nil }
        return SolanaPendingBroadcast.payer(ofTransaction: transaction)
    }

    private func snapshotLocked(
        for scope: SolanaPendingBroadcastScope,
        state: SolanaPendingBroadcastJournal.State
    ) throws -> SolanaPendingBroadcastSnapshot? {
        guard !state.blocked else { throw SolanaPendingBroadcastStoreError.unreadableRecord }
        let key = Self.key(for: scope)
        let archiveKey = Self.archiveKey(for: scope)
        let preference = userDefaults.object(forKey: key)
        let archive = userDefaults.object(forKey: archiveKey)
        if archive != nil || (preference != nil && !(preference is Data)) {
            try preserveConflict(preference: preference, archive: archive, scope: scope, state: state)
        }
        let mirror = preference as? Data
        // Once migrated, the journal is authoritative. A byte-exact historical mirror is
        // stale cache, including after clear. A novel external value is ambiguous: retain
        // both histories and block the scope instead of silently choosing a payment.
        if !state.revision.isEmpty, let mirror, mirror != state.bytes,
           !state.containsHistoricalRecord(mirror) {
            try preserveConflict(preference: mirror, archive: nil, scope: scope, state: state)
        }
        let data = state.revision.isEmpty ? mirror : state.bytes
        guard let data else { return nil }
        let record: SolanaPendingBroadcast
        do {
            record = try Self.decoder.decode(SolanaPendingBroadcast.self, from: data)
            _ = try record.validatedTransaction(for: scope)
        } catch {
            logger?.error("Unreadable Solana pending broadcast record was preserved: \(error)")
            try preserveConflict(preference: data, archive: nil, scope: scope, state: state)
            throw SolanaPendingBroadcastStoreError.unreadableRecord
        }
        if state.revision.isEmpty {
            try state.append(data)
        }
        return SolanaPendingBroadcastSnapshot(record: record, bytes: data, revision: state.revision)
    }

    private func preserveConflict(
        preference: Any?, archive: Any?, scope: SolanaPendingBroadcastScope,
        state: SolanaPendingBroadcastJournal.State
    ) throws {
        var conflicts: [SolanaPendingBroadcastJournal.Conflict] = []
        if let preference {
            try conflicts.append(.init(key: Self.key(for: scope), value: preference))
        }
        if let archive {
            try conflicts.append(.init(key: Self.archiveKey(for: scope), value: archive))
        }
        try state.block(conflicts)
        throw SolanaPendingBroadcastStoreError.unreadableRecord
    }

    /// Insert only. An existing valid payment is just as authoritative as unreadable data, and
    /// one that another wallet filed for this account as much as this wallet's own.
    func save(_ record: SolanaPendingBroadcast, for scope: SolanaPendingBroadcastScope) throws {
        _ = try admit(record, for: scope)
    }

    func admit(
        _ record: SolanaPendingBroadcast, for scope: SolanaPendingBroadcastScope
    ) throws -> SolanaPendingBroadcastSnapshot {
        let data = try Self.encoder.encode(record)
        guard let payer = try record.validatedTransaction(for: scope).accountKeys.first else {
            throw SolanaPendingBroadcastStoreError.invalidRecord
        }
        return try acquireJournal().withSession { session in
            let state = try session.state(for: scope)
            guard try snapshotLocked(for: scope, state: state) == nil,
                  try heldByOtherWallets(than: scope, payer: payer, session: session).isEmpty else {
                throw SolanaPendingBroadcastStoreError.existingRecord
            }
            let key = Self.key(for: scope)
            userDefaults.set(data, forKey: key)
            guard userDefaults.data(forKey: key) == data else { throw SolanaPendingBroadcastStoreError.notPersisted }
            try state.append(data)
            guard userDefaults.data(forKey: key) == data else { throw SolanaPendingBroadcastStoreError.notPersisted }
            return SolanaPendingBroadcastSnapshot(record: record, bytes: data, revision: state.revision)
        }
    }

    func markReported(
        _ expected: SolanaPendingBroadcastSnapshot, for scope: SolanaPendingBroadcastScope
    ) throws -> Bool {
        try acquireJournal().withState(for: scope) { state in
            guard try matchesLocked(expected, scope: scope, state: state) else { return false }
            guard var object = try JSONSerialization.jsonObject(with: expected.bytes) as? [String: Any] else {
                throw SolanaPendingBroadcastStoreError.unreadableRecord
            }
            object["reportedAsSent"] = true
            let data = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
            userDefaults.set(data, forKey: Self.key(for: scope))
            guard userDefaults.data(forKey: Self.key(for: scope)) == data else {
                throw SolanaPendingBroadcastStoreError.notPersisted
            }
            try state.append(data)
            return userDefaults.data(forKey: Self.key(for: scope)) == data
        }
    }

    func clear(_ expected: SolanaPendingBroadcastSnapshot, for scope: SolanaPendingBroadcastScope) -> Bool {
        do {
            return try acquireJournal().withState(for: scope) { state in
                guard try matchesLocked(expected, scope: scope, state: state) else { return false }
                userDefaults.removeObject(forKey: Self.key(for: scope))
                guard userDefaults.object(forKey: Self.key(for: scope)) == nil else { return false }
                try state.append(nil)
                return userDefaults.object(forKey: Self.key(for: scope)) == nil
            }
        } catch { return false }
    }

    private func matchesLocked(
        _ expected: SolanaPendingBroadcastSnapshot,
        scope: SolanaPendingBroadcastScope,
        state: SolanaPendingBroadcastJournal.State
    ) throws -> Bool {
        guard expected.record.scope == scope,
              let current = try snapshotLocked(for: scope, state: state) else { return false }
        return current.bytes == expected.bytes && current.revision == expected.revision
    }

    func clear(signature: String, for scope: SolanaPendingBroadcastScope) {
        guard let expected = try? snapshot(for: scope), expected.record.signature == signature else { return }
        _ = clear(expected, for: scope)
    }

    private static func archiveKey(for scope: SolanaPendingBroadcastScope) -> String {
        [unreadableKeyPrefix, scope.walletId, scope.chainId].joined(separator: ":")
    }

    static func key(for scope: SolanaPendingBroadcastScope) -> String {
        [keyPrefix, scope.walletId, scope.chainId].joined(separator: ":")
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()
}

/// The account that signs and pays, on one network, whichever wallet it is used from.
struct SolanaSendingAccount: Hashable {
    let chainId: String
    let address: String

    init(chainId: String, address: String) {
        self.chainId = SolanaPendingBroadcastScope(walletId: "", chainId: chainId).chainId
        self.address = address
    }
}

/// What this run of the app learned about payments and has told a screen, but not yet seen the user
/// told. It is kept in memory only: after a restart the next transfer looks the payment up again.
final class SolanaUnseenResults {
    enum Result {
        /// It landed, or no node can show any more whether it did. Nothing further will be learned.
        case settled
        /// A node accepted it and it is on its way.
        case accepted
    }

    static let shared = SolanaUnseenResults()

    private let lock = NSLock()
    private var results: [String: Result] = [:]

    func note(_ result: Result, for signature: String) {
        lock.withLock { results[signature] = result }
    }

    func result(for signature: String) -> Result? {
        lock.withLock { results[signature] }
    }

    func forget(_ signature: String) {
        lock.withLock { results[signature] = nil }
    }
}

/// One transferable attempt per account/network, so two wallets with the same account can't
/// send at the same moment. The monitor is never held over RPC awaits.
/// The exact token prevents an obsolete completion from releasing a newer attempt.
final class SolanaSubmissionRegistry {
    static let shared = SolanaSubmissionRegistry()

    final class Attempt {
        fileprivate let account: SolanaSendingAccount
        fileprivate init(account: SolanaSendingAccount) {
            self.account = account
        }
    }

    private let lock = NSLock()
    private var active: [SolanaSendingAccount: Attempt] = [:]

    func begin(_ account: SolanaSendingAccount) -> Attempt? {
        lock.lock()
        defer { lock.unlock() }
        guard active[account] == nil else { return nil }
        let attempt = Attempt(account: account)
        active[account] = attempt
        return attempt
    }

    func owns(_ attempt: Attempt, account: SolanaSendingAccount) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return attempt.account == account && active[account] === attempt
    }

    func end(_ attempt: Attempt) {
        lock.lock()
        defer { lock.unlock() }
        guard active[attempt.account] === attempt else { return }
        active.removeValue(forKey: attempt.account)
    }
}
