import Foundation

/// A signed Solana transaction the wallet handed to the cluster. While it exists the wallet
/// signs nothing new for this wallet and network: a retry after a lost reply would otherwise
/// sign a second transaction with a fresh blockhash, and both could land. A Solana transaction
/// can only land until its blockhash expires (`lastValidBlockHeight`), but an unreadable or
/// unbound record cannot establish that outcome. It holds the signed transaction (public
/// once broadcast) and never key material.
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

    /// The height is not covered by the signature. This only rejects impossible values;
    /// a positive stored height is not independently proven expiry information.
    func validatedTransaction(for scope: SolanaPendingBroadcastScope) throws -> ParsedSolanaTransaction {
        guard SolanaPendingBroadcastScope(walletId: walletId, chainId: chainId) == scope,
              lastValidBlockHeight >= 0 else {
            throw SolanaPendingBroadcastStoreError.invalidRecord
        }
        return try SolanaTransactionSigner.verifySerializedTransaction(
            base64: transactionBase64, expectedSignature: signature
        )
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

enum SolanaPendingBroadcastReadState: Equatable {
    case absent
    case pending(SolanaPendingBroadcast)
    case unreadable
}

protocol SolanaPendingBroadcastStoring: AnyObject {
    /// Payment admission must distinguish an absent record from preserved unreadable data.
    func readState(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcastReadState
    func pending(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcast?
    func save(_ record: SolanaPendingBroadcast, for scope: SolanaPendingBroadcastScope) throws
    /// Removes the record only if it is still the one for `signature`.
    func clear(signature: String, for scope: SolanaPendingBroadcastScope)
}

extension SolanaPendingBroadcastStoring {
    func readState(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcastReadState {
        pending(for: scope).map(SolanaPendingBroadcastReadState.pending) ?? .absent
    }
}

enum SolanaPendingBroadcastStoreError: Error, Equatable {
    case notPersisted
    case unreadableRecord
    case invalidRecord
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
        guard case let .pending(record) = readState(for: scope) else { return nil }
        return record
    }

    func readState(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcastReadState {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return readStateLocked(for: scope)
    }

    private func readStateLocked(for scope: SolanaPendingBroadcastScope) -> SolanaPendingBroadcastReadState {
        // Older versions moved unreadable bytes here and removed the active key. Their
        // original outcome is still unknown, including when a newer active record exists.
        let archiveKey = [Self.unreadableKeyPrefix, scope.walletId, scope.chainId].joined(separator: ":")
        guard userDefaults.object(forKey: archiveKey) == nil else { return .unreadable }
        let key = Self.key(for: scope)
        guard let value = userDefaults.object(forKey: key) else { return .absent }
        guard let data = value as? Data else { return .unreadable }
        do {
            let record = try Self.decoder.decode(SolanaPendingBroadcast.self, from: data)
            _ = try record.validatedTransaction(for: scope)
            return .pending(record)
        } catch {
            logger?.error("Unreadable Solana pending broadcast record was preserved: \(error)")
            return .unreadable
        }
    }

    func save(_ record: SolanaPendingBroadcast, for scope: SolanaPendingBroadcastScope) throws {
        let data = try Self.encoder.encode(record)

        Self.lock.lock()
        defer { Self.lock.unlock() }

        guard readStateLocked(for: scope) != .unreadable else {
            throw SolanaPendingBroadcastStoreError.unreadableRecord
        }
        _ = try record.validatedTransaction(for: scope)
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
            case let .pending(record) = readStateLocked(for: scope),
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
