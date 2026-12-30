import Foundation

/// A signed Bitcoin transaction the wallet handed to the network without learning whether the
/// network took it. While one exists for an account, no wallet that has the account may build
/// another payment from different coins: if the first is still in flight, both would confirm and
/// the user would pay twice. It holds the signed transaction (public data once broadcast) and never
/// any key material.
struct BitcoinPendingBroadcast: Codable, Equatable {
    struct Input: Codable, Equatable {
        let txid: String
        let vout: Int64
        let valueSats: Int64

        var outpoint: BitcoinOutpoint {
            BitcoinOutpoint(txid: txid, vout: vout)
        }
    }

    /// An earlier unresolved transfer the user chose to replace with this one. It spends some
    /// of the same coins, so at most one of the two can ever confirm.
    struct Replaced: Codable, Equatable {
        let txid: String
        let amountSats: Int64
        let recipientAddress: String
    }

    private(set) var walletId: String
    let chainId: String
    let txid: String
    let txHex: String
    let amountSats: Int64
    let feeSats: Int64
    let recipientAddress: String
    private(set) var inputs: [Input]
    let createdAt: Date
    /// The first receive address of the account that pays, which names it in every wallet.
    /// Missing on records of earlier versions; their input keys name the account then.
    let sourceAddress: String?
    /// Set when the user chose to replace this transfer. The next payment must then spend
    /// every one of `inputs`, which makes it conflict with this transaction.
    var replacementAllowedAt: Date?
    /// Every transfer this one supersedes, by name: the ones it replaced and what those replaced.
    let replaced: [Replaced]
    /// The transfers it replaced itself, each as it was recorded. This one spends every coin of
    /// theirs, but its own fate says nothing about them: once it can't confirm, they still can.
    /// Nil on records of earlier versions, which know them by name only.
    let superseded: [BitcoinPendingBroadcast]?

    init(
        walletId: String,
        chainId: String,
        txid: String,
        txHex: String,
        amountSats: Int64,
        feeSats: Int64,
        recipientAddress: String,
        inputs: [Input],
        createdAt: Date,
        sourceAddress: String? = nil,
        replacementAllowedAt: Date? = nil,
        replaced: [Replaced] = [],
        superseded: [BitcoinPendingBroadcast]? = nil
    ) {
        self.walletId = walletId
        self.chainId = chainId
        self.txid = txid
        self.txHex = txHex
        self.amountSats = amountSats
        self.feeSats = feeSats
        self.recipientAddress = recipientAddress
        self.inputs = inputs
        self.createdAt = createdAt
        self.sourceAddress = sourceAddress
        self.replacementAllowedAt = replacementAllowedAt
        self.replaced = replaced
        self.superseded = superseded
    }

    /// The wallet and network it is filed under.
    var scope: BitcoinPendingBroadcastScope {
        BitcoinPendingBroadcastScope(walletId: walletId, chainId: chainId)
    }

    var asReplaced: Replaced {
        Replaced(txid: txid, amountSats: amountSats, recipientAddress: recipientAddress)
    }

    /// The transfers a payment replacing this one supersedes: this one and everything it
    /// replaced itself.
    var replacementLineage: [Replaced] {
        replaced + [asReplaced]
    }

    /// The same transfer in a slot of its own, for when another transfer took the one it had.
    var filedAlone: BitcoinPendingBroadcast {
        var record = self
        record.walletId = [walletId, txid].joined(separator: "/")
        return record
    }

    /// What may still confirm now that this transfer can't, because other confirmed transactions
    /// spent `lost` of its coins: the transfers it replaced.
    ///
    /// A record of an earlier version only names them. Each spends coins of this one, so the record
    /// stays for them with the coins that are left. That ends when one of them shows up, when the
    /// last coin is spent elsewhere, or when the user replaces it: the next payment then spends
    /// every coin left and excludes whichever of them could still confirm.
    func mayStillConfirm(without lost: Set<BitcoinOutpoint>) -> [BitcoinPendingBroadcast] {
        if let superseded {
            return superseded
        }
        var record = self
        record.inputs = inputs.filter { !lost.contains($0.outpoint.normalized) }
        return replaced.isEmpty || record.inputs.isEmpty ? [] : [record]
    }

    /// What may still confirm now that `txid`, a transfer this one superseded, reached the network:
    /// each superseded transfer that shares no coin with it. This one does share one.
    func mayStillConfirm(after txid: String) -> [BitcoinPendingBroadcast] {
        mayStillConfirm(after: txid, spending: Set(recorded(txid)?.inputs.map(\.outpoint.normalized) ?? []))
    }

    private func mayStillConfirm(after txid: String, spending coins: Set<BitcoinOutpoint>) -> [BitcoinPendingBroadcast] {
        (superseded ?? []).flatMap { transfer -> [BitcoinPendingBroadcast] in
            let isSuperseding = transfer.replacementLineage.contains { $0.txid.lowercased() == txid.lowercased() }
            let conflicts = transfer.inputs.contains { coins.contains($0.outpoint.normalized) }
            // One that knows its own replaced transfers by name only is judged later, coin by coin.
            let namesOthers = transfer.superseded == nil && !transfer.replaced.isEmpty
            guard isSuperseding || (conflicts && !namesOthers) else { return [transfer] }
            return transfer.mayStillConfirm(after: txid, spending: coins)
        }
    }

    private func recorded(_ txid: String) -> BitcoinPendingBroadcast? {
        for transfer in superseded ?? [] {
            if transfer.txid.lowercased() == txid.lowercased() { return transfer }
            if let earlier = transfer.recorded(txid) { return earlier }
        }
        return nil
    }
}

/// One wallet on one Bitcoin network. Chain aliases (`bitcoin:mainnet`, `bitcoin-mainnet`)
/// resolve to the same scope so a record written under one is found under the other. It says
/// where a record is filed; what the record holds is its account, in every wallet that has it.
struct BitcoinPendingBroadcastScope: Hashable {
    let walletId: String
    let chainId: String

    init(walletId: String, chainId: String) {
        self.walletId = walletId
        self.chainId = UniversalWalletRegistry.bitcoinNetwork(for: chainId)?.chainId ?? chainId.lowercased()
    }
}

/// The account that signs and pays, on one network, whichever wallet it is used from.
struct BitcoinSendingAccount {
    /// Its first receive address, `.../0/0` of BIP84.
    let address: String
    /// Its public descriptor, if the wallet has one. Without it only that first address is known.
    let descriptor: BitcoinKeyDerivation.AccountDescriptor?

    enum Ownership {
        case own
        case foreign
        /// The record names no account this one can be compared with.
        case unknown
    }

    /// Whether the account signed a transaction never changes, and telling another account's apart takes a search
    /// through all of this one's keys: one send asks several times and searches once.
    private static let searched = NSCache<NSString, NSNumber>()

    func ownership(of record: BitcoinPendingBroadcast) -> Ownership {
        if let source = record.sourceAddress {
            return source.caseInsensitiveCompare(address) == .orderedSame ? .own : .foreign
        }
        let keys = Set(BitcoinSignedInputs.publicKeys(txHex: record.txHex))
        guard !keys.isEmpty else {
            return .unknown
        }
        let network: BitcoinKeyDerivation.Network =
            record.scope.chainId == UniversalWalletRegistry.bitcoinTestnet.chainId ? .testnet : .mainnet
        let addresses = keys.compactMap { try? BitcoinKeyDerivation.address(fromPublicKey: $0, network: network) }
        if addresses.contains(address) {
            return .own
        }
        guard let descriptor, descriptor.network == network else {
            return .unknown
        }
        // One input key of the account is enough: a transaction is signed by one account.
        let accounts = [descriptor, descriptor.wrappedDescriptor].compactMap { $0 }
        let search = [address, String(accounts.count), record.txHex].joined(separator: "/") as NSString
        let signed = Self.searched.object(forKey: search)?.boolValue ?? accounts.contains {
            $0.derivesAny(of: keys, upTo: BitcoinReceiveDiscovery.defaultMaxLookahead)
        }
        Self.searched.setObject(NSNumber(value: signed), forKey: search)
        if signed {
            return .own
        }
        // Without the wrapped half, coins on the account's other addresses can't be told apart.
        return accounts.count == 2 ? .foreign : .unknown
    }
}

/// The public keys in the witnesses of a transaction this app signed: one per input.
enum BitcoinSignedInputs {
    static func publicKeys(txHex: String) -> [Data] {
        guard let bytes = try? Data(hexStringSSF: txHex) else {
            return []
        }
        var reader = Reader(bytes: Array(bytes))
        return (try? reader.witnessKeys()) ?? []
    }

    private enum ReadError: Error { case malformed }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        mutating func witnessKeys() throws -> [Data] {
            _ = try take(4)
            guard try take(2) == [0, 1] else { throw ReadError.malformed }
            let inputs = try count()
            for _ in 0 ..< inputs {
                _ = try take(36)
                _ = try take(count())
                _ = try take(4)
            }
            for _ in try 0 ..< count() {
                _ = try take(8)
                _ = try take(count())
            }
            var keys: [Data] = []
            for _ in 0 ..< inputs {
                // P2WPKH, native or wrapped: the signature, then the key.
                let items = try (0 ..< count()).map { _ in try take(count()) }
                guard items.count == 2, items[1].count == 33 else { throw ReadError.malformed }
                keys.append(Data(items[1]))
            }
            return keys
        }

        private mutating func take(_ length: Int) throws -> [UInt8] {
            guard length >= 0, length <= bytes.count - offset else { throw ReadError.malformed }
            defer { offset += length }
            return Array(bytes[offset ..< offset + length])
        }

        private mutating func count() throws -> Int {
            let first = try take(1)[0]
            let width = [0xFD: 2, 0xFE: 4][first] ?? 0
            guard first != 0xFF else { throw ReadError.malformed }
            return try width == 0 ? Int(first) : take(width).reversed().reduce(0) { $0 << 8 | Int($1) }
        }
    }
}

private extension BitcoinKeyDerivation.AccountDescriptor {
    /// Whether any of `keys` is a receive or change key of the account, as far as the wallet ever
    /// looks for coins.
    func derivesAny(of keys: Set<Data>, upTo limit: Int) -> Bool {
        let branches = (UInt32(0) ... 1).compactMap {
            try? BitcoinKeyDerivation.publicChild(publicKey: publicKey, chainCode: chainCode, index: $0)
        }
        return (0 ... UInt32(limit)).contains { index in
            branches.contains { branch in
                let child = try? BitcoinKeyDerivation.publicChild(
                    publicKey: branch.publicKey, chainCode: branch.chainCode, index: index
                )
                return child.map { keys.contains($0.publicKey) } ?? false
            }
        }
    }
}

protocol BitcoinPendingBroadcastStoring: AnyObject {
    func pending(for scope: BitcoinPendingBroadcastScope) -> BitcoinPendingBroadcast?
    /// The records other wallets filed on the scope's network, oldest first. Each stays where it
    /// is; which of them hold an account is `BitcoinSendingAccount.ownership(of:)`.
    func pendingInOtherWallets(than scope: BitcoinPendingBroadcastScope) -> [BitcoinPendingBroadcast]
    func save(_ record: BitcoinPendingBroadcast, for scope: BitcoinPendingBroadcastScope) throws
    /// Removes the record only if it is still the one for `txid`.
    func clear(txid: String, for scope: BitcoinPendingBroadcastScope)
}

extension BitcoinPendingBroadcastStoring {
    func pendingInOtherWallets(than _: BitcoinPendingBroadcastScope) -> [BitcoinPendingBroadcast] {
        []
    }
}

enum BitcoinPendingBroadcastStoreError: Error, Equatable {
    case notPersisted
}

/// `UserDefaults` keeps the record across app restarts, so a transfer interrupted by a crash
/// or a kill between signing and the node's reply is still known on the next launch.
final class BitcoinPendingBroadcastStore: BitcoinPendingBroadcastStoring {
    static let shared = BitcoinPendingBroadcastStore()

    private static let keyPrefix = "bitcoin.pending_broadcast"
    private static let unreadableKeyPrefix = "bitcoin.pending_broadcast.unreadable"
    private static let lock = NSLock()

    private let userDefaults: UserDefaults
    private let logger: LoggerProtocol?

    init(userDefaults: UserDefaults = .standard, logger: LoggerProtocol? = Logger.shared) {
        self.userDefaults = userDefaults
        self.logger = logger
    }

    func pending(for scope: BitcoinPendingBroadcastScope) -> BitcoinPendingBroadcast? {
        Self.lock.lock()
        defer { Self.lock.unlock() }

        let key = Self.key(for: scope)
        guard let data = userDefaults.data(forKey: key) else {
            return nil
        }
        do {
            return try Self.decoder.decode(BitcoinPendingBroadcast.self, from: data)
        } catch {
            // Only this class writes the key, so this means a damaged preference file. Keep
            // the bytes for diagnosis instead of deleting them, and do not let them lock the
            // wallet's Bitcoin forever.
            userDefaults.set(data, forKey: Self.unreadableKey(for: scope))
            userDefaults.removeObject(forKey: key)
            logger?.error("Unreadable Bitcoin pending broadcast record was set aside: \(error)")
            return nil
        }
    }

    /// Read from the preferences themselves: a wallet that was removed still has its record. One
    /// that can't be read holds no account; its own wallet sets it aside when it next looks.
    func pendingInOtherWallets(than scope: BitcoinPendingBroadcastScope) -> [BitcoinPendingBroadcast] {
        Self.lock.lock()
        defer { Self.lock.unlock() }

        let prefix = Self.keyPrefix + ":", own = Self.key(for: scope)
        return userDefaults.dictionaryRepresentation().compactMap { key, value -> BitcoinPendingBroadcast? in
            guard key.hasPrefix(prefix), key != own, let data = value as? Data,
                  let record = try? Self.decoder.decode(BitcoinPendingBroadcast.self, from: data),
                  record.scope.chainId == scope.chainId, Self.key(for: record.scope) == key else {
                return nil
            }
            return record
        }
        .sorted { ($0.createdAt, $0.txid) < ($1.createdAt, $1.txid) }
    }

    func save(_ record: BitcoinPendingBroadcast, for scope: BitcoinPendingBroadcastScope) throws {
        let data = try Self.encoder.encode(record)

        Self.lock.lock()
        defer { Self.lock.unlock() }

        let key = Self.key(for: scope)
        userDefaults.set(data, forKey: key)
        guard userDefaults.data(forKey: key) == data else {
            throw BitcoinPendingBroadcastStoreError.notPersisted
        }
    }

    func clear(txid: String, for scope: BitcoinPendingBroadcastScope) {
        Self.lock.lock()
        defer { Self.lock.unlock() }

        let key = Self.key(for: scope)
        guard
            let data = userDefaults.data(forKey: key),
            let record = try? Self.decoder.decode(BitcoinPendingBroadcast.self, from: data),
            record.txid == txid
        else {
            return
        }
        userDefaults.removeObject(forKey: key)
    }

    static func key(for scope: BitcoinPendingBroadcastScope) -> String {
        [keyPrefix, scope.walletId, scope.chainId].joined(separator: ":")
    }

    private static func unreadableKey(for scope: BitcoinPendingBroadcastScope) -> String {
        [unreadableKeyPrefix, scope.walletId, scope.chainId].joined(separator: ":")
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

/// What the indexers can prove about a transfer whose broadcast outcome is unknown.
enum BitcoinPendingBroadcastStatus: Equatable {
    /// An indexer has the transaction, in its mempool or in a block: it was sent.
    case seen(confirmed: Bool)
    /// A transfer this one was meant to replace is the one that reached the network.
    case replacedTransferSeen(txid: String)
    /// These of its coins were spent by different confirmed transactions: it can never confirm. A
    /// transfer it replaced that spends none of them still can.
    case dead(lost: Set<BitcoinOutpoint>)
    /// Nothing proves either outcome; it may still be in flight.
    case unknown
}

/// Looks an unresolved transfer up without building or signing anything.
final class BitcoinPendingBroadcastResolver {
    private let client: BitcoinIndexerClientProtocol

    init(client: BitcoinIndexerClientProtocol) {
        self.client = client
    }

    func status(
        of record: BitcoinPendingBroadcast,
        network: BitcoinIndexerNetwork,
        baseURL: String?
    ) async -> BitcoinPendingBroadcastStatus {
        if let status = try? await client.transactionStatus(txid: record.txid, network: network, baseURL: baseURL) {
            return .seen(confirmed: status.confirmed)
        }
        for replaced in record.replaced.reversed() {
            let status = try? await client.transactionStatus(txid: replaced.txid, network: network, baseURL: baseURL)
            if status != nil {
                return .replacedTransferSeen(txid: replaced.txid)
            }
        }

        // The mempool view of one service can lag another's, but who spent a coin is a fact:
        // if anything other than this transaction spent one of its inputs in a block, this
        // transaction is invalid for good.
        var lost = Set<BitcoinOutpoint>()
        for input in record.inputs {
            guard
                let outspend = try? await client.outspend(
                    txid: input.txid,
                    vout: input.vout,
                    network: network,
                    baseURL: baseURL
                ),
                outspend.spent,
                let spender = outspend.txid?.lowercased()
            else {
                continue
            }

            if spender == record.txid.lowercased() {
                return .seen(confirmed: outspend.status?.confirmed ?? false)
            }
            if let replaced = record.replaced.first(where: { $0.txid.lowercased() == spender }) {
                return .replacedTransferSeen(txid: replaced.txid)
            }
            if outspend.status?.confirmed == true {
                lost.insert(input.outpoint.normalized)
            }
        }

        return lost.isEmpty ? .unknown : .dead(lost: lost)
    }
}
