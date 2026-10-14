import Foundation

/// A signed Solana transaction the wallet handed to the cluster. While it exists the wallet
/// signs nothing new for this wallet and network: a retry after a lost reply would otherwise
/// sign a second transaction with a fresh blockhash, and both could land. A Solana transaction
/// can only land until its blockhash expires (`lastValidBlockHeight`), so every record
/// resolves within minutes. It holds the signed transaction (public once broadcast) and never
/// key material.
struct SolanaPendingBroadcast: Codable, Equatable {
    let walletId: String
    let chainId: String
    let signature: String
    let transactionBase64: String
    let lastValidBlockHeight: Int64
    let createdAt: Date
    /// The user was told the transfer was sent (a node accepted it) before it was confirmed.
    var reportedAsSent: Bool
    /// Missing on historical records. Never infer it from the currently selected endpoint.
    let genesisHash: String?

    init(
        walletId: String,
        chainId: String,
        signature: String,
        transactionBase64: String,
        lastValidBlockHeight: Int64,
        createdAt: Date,
        reportedAsSent: Bool,
        genesisHash: String? = nil
    ) {
        self.walletId = walletId
        self.chainId = chainId
        self.signature = signature
        self.transactionBase64 = transactionBase64
        self.lastValidBlockHeight = lastValidBlockHeight
        self.createdAt = createdAt
        self.reportedAsSent = reportedAsSent
        self.genesisHash = genesisHash
    }
}

/// One wallet on one Solana network; chain aliases resolve to the same scope.
struct SolanaPendingBroadcastScope: Hashable {
    let walletId: String
    let chainId: String

    init(walletId: String, chainId: String) {
        self.walletId = walletId
        self.chainId = UniversalWalletChainAccountSupport.canonicalChainId(for: chainId).lowercased()
    }
}

protocol SolanaPendingBroadcastStoring: AnyObject {
    func pending(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcast?
    func save(_ record: SolanaPendingBroadcast, for scope: SolanaPendingBroadcastScope) throws
    /// Removes the record only if it is still the one for `signature`.
    func clear(signature: String, for scope: SolanaPendingBroadcastScope)
}

enum SolanaPendingBroadcastStoreError: Error, Equatable {
    case notPersisted
}

/// `UserDefaults` keeps the record across restarts, so a transfer interrupted between signing
/// and the node's reply is still checked on the next launch.
final class SolanaPendingBroadcastStore: SolanaPendingBroadcastStoring {
    static let shared = SolanaPendingBroadcastStore()

    private static let keyPrefix = "solana.pending_broadcast"
    private static let unreadableKeyPrefix = "solana.pending_broadcast.unreadable"
    private static let lock = NSLock()

    private let userDefaults: UserDefaults
    private let logger: LoggerProtocol?

    init(userDefaults: UserDefaults = .standard, logger: LoggerProtocol? = Logger.shared) {
        self.userDefaults = userDefaults
        self.logger = logger
    }

    func pending(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcast? {
        Self.lock.lock()
        defer { Self.lock.unlock() }

        let key = Self.key(for: scope)
        guard let data = userDefaults.data(forKey: key) else {
            return nil
        }
        do {
            return try Self.decoder.decode(SolanaPendingBroadcast.self, from: data)
        } catch {
            // Only this class writes the key, so this is a damaged preference file. Keep the
            // bytes for diagnosis and do not let them lock the wallet's Solana for good.
            userDefaults.set(data, forKey: [Self.unreadableKeyPrefix, scope.walletId, scope.chainId].joined(separator: ":"))
            userDefaults.removeObject(forKey: key)
            logger?.error("Unreadable Solana pending broadcast record was set aside: \(error)")
            return nil
        }
    }

    func save(_ record: SolanaPendingBroadcast, for scope: SolanaPendingBroadcastScope) throws {
        let data = try Self.encoder.encode(record)

        Self.lock.lock()
        defer { Self.lock.unlock() }

        let key = Self.key(for: scope)
        userDefaults.set(data, forKey: key)
        guard userDefaults.data(forKey: key) == data else {
            throw SolanaPendingBroadcastStoreError.notPersisted
        }
    }

    func clear(signature: String, for scope: SolanaPendingBroadcastScope) {
        Self.lock.lock()
        defer { Self.lock.unlock() }

        let key = Self.key(for: scope)
        guard
            let data = userDefaults.data(forKey: key),
            let record = try? Self.decoder.decode(SolanaPendingBroadcast.self, from: data),
            record.signature == signature
        else {
            return
        }
        userDefaults.removeObject(forKey: key)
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
