import Foundation
import IrohaCrypto
import RobinHood
import SoraKeystore
import SSFCrypto
import SSFModels
import SSFUtils

protocol MetaAccountOperationFactoryProtocol {
    func newMetaAccountOperation(request: MetaAccountImportMnemonicRequest, isBackuped: Bool) -> BaseOperation<MetaAccountModel>
    func newMetaAccountOperation(request: MetaAccountImportSeedRequest, isBackuped: Bool) -> BaseOperation<MetaAccountModel>
    func newMetaAccountOperation(request: MetaAccountImportKeystoreRequest, isBackuped: Bool) -> BaseOperation<MetaAccountModel>

    func importChainAccountOperation(request: ChainAccountImportMnemonicRequest) -> BaseOperation<MetaAccountModel>
    func importChainAccountOperation(request: ChainAccountImportSeedRequest) -> BaseOperation<MetaAccountModel>
    func importChainAccountOperation(request: ChainAccountImportKeystoreRequest) -> BaseOperation<MetaAccountModel>
}

/// Binds a Keychain mutation to the later wallet-store save performed by the
/// import/confirmation interactors. The operation writes first so a persisted
/// account never lacks its signer, then restores the exact prior Keychain state
/// if wallet persistence fails.
protocol PersistenceBoundKeychainOperation: AnyObject {
    func commitKeychainChanges()
    func rollbackKeychainChanges() throws
}

enum ImportKeychainPersistence {
    @discardableResult
    static func rollback(_ operation: BaseOperation<MetaAccountModel>, after error: Error) -> Error {
        do {
            try (operation as? PersistenceBoundKeychainOperation)?.rollbackKeychainChanges()
            return error
        } catch let rollbackError {
            Logger.shared.error("Import failed and key rollback failed: " +
                "\(error.localizedDescription); \(rollbackError.localizedDescription)")
            return rollbackError
        }
    }
}

/// Coordinates issued import writes until the wallet store acknowledges them.
/// Revisions are scoped to the underlying Keychain domain, not the factory instance.
/// This protects overlapping imports in this process; it is not a crash journal.
final class ImportKeychainTransaction: KeystoreProtocol {
    private enum Domain: Hashable { case system, object(ObjectIdentifier) }
    private struct Tag: Hashable { let domain: Domain; let name: String }
    private enum State { case pending, committed, rolledBack }
    private struct Revision { let owner: UUID; let value: Data; var state: State }
    private struct Entry {
        let store: KeystoreProtocol // Retains injected store identity until outstanding revisions settle.
        let original: Data?
        var visible: Data?
        var revisions: [Revision]
        var desired: Data? {
            revisions.last(where: { $0.state != .rolledBack })?.value ?? original
        }
    }

    /// These identities follow the actual KeystoreTagV2 namespace. Metadata, network
    /// aliases and unrelated inventory edits cannot hide a still-referenced signer.
    private enum AccountIdentity: Hashable {
        case substrate(String), ethereum(String), ton(String), chain(String, Data)
    }

    private struct PublicationKey: Hashable { let domain: Domain; let identity: AccountIdentity }
    private struct Publication {
        weak var store: AnyObject?
        let requiredTags: Set<String>
    }

    private static let lock = NSRecursiveLock()
    private static var entries: [Tag: Entry] = [:]
    /// Only identities issued in this process are tracked. No historical/view-only model
    /// is reclassified by inferred missing-key rules; no secret bytes are retained here.
    private static var publications: [PublicationKey: Publication] = [:]

    private let keystore: KeystoreProtocol
    private let domain: Domain
    private let owner = UUID()
    private var touched: Set<Tag> = []
    private var written: Set<Tag> = []
    private var state = State.pending
    private var inheritedRequirements: [AccountIdentity: Set<String>] = [:]

    init(keystore: KeystoreProtocol) {
        self.keystore = keystore
        // SoraKeystore.Keychain instances address the same application-tag namespace.
        domain = keystore is Keychain ? .system : .object(ObjectIdentifier(keystore))
    }

    private func value(for name: String) throws -> Data? {
        do { return try keystore.fetchKey(for: name) }
        catch KeystoreError.noKeyFound { return nil }
    }

    private static func retainOrFinish(_ entry: Entry, for tag: Tag) {
        if !entry.revisions.contains(where: { $0.state == .pending }), entry.visible == entry.desired {
            entries.removeValue(forKey: tag)
        } else {
            entries[tag] = entry
        }
    }

    private func write(_ value: Data, tag name: String, updating: Bool) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard state == .pending else { throw KeystoreError.unexpectedFail }
        let tag = Tag(domain: domain, name: name)
        let prior = try self.value(for: name)
        guard (prior != nil) == updating else {
            throw updating ? KeystoreError.noKeyFound : KeystoreError.duplicatedItem
        }
        // A nonparticipant changed the item: retain its current value as the new baseline.
        // Never restore an old snapshot over a different observed owner.
        var entry = Self.entries[tag].flatMap { $0.visible == prior ? $0 : nil }
            ?? Entry(store: keystore, original: prior, visible: prior, revisions: [])
        entry.revisions.append(Revision(owner: owner, value: value, state: .pending))
        entry.visible = value
        touched.insert(tag)
        written.insert(tag)
        Self.entries[tag] = entry
        do {
            if updating {
                try keystore.updateKey(value, with: name)
            } else {
                try keystore.addKey(value, with: name)
            }
        } catch {
            // A backend may throw after mutation. Keep that attempted revision so
            // rollback owns it. If it provably did not write, discard only this attempt.
            if let observed = try? self.value(for: name), observed != value {
                if observed == prior {
                    entry.revisions.removeLast()
                    entry.visible = prior
                    Self.retainOrFinish(entry, for: tag)
                } else {
                    Self.entries.removeValue(forKey: tag)
                }
            }
            throw error
        }
    }

    /// Keep the exact model's still-provisional keys alive while a newer import uses it.
    /// Acquisition shares rollback's lock, including the existence check for previously
    /// issued material. An already rolled-back provisional model cannot be published.
    func acquireDependencies(of wallet: MetaAccountModel) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard state == .pending else { throw KeystoreError.unexpectedFail }
        for identity in Self.secretTagGroups(for: wallet).keys {
            let key = PublicationKey(domain: domain, identity: identity)
            if let publication = Self.publications[key],
               domain == .system || publication.store === keystore {
                for name in publication.requiredTags {
                    guard try value(for: name) != nil else { throw KeystoreError.noKeyFound }
                }
                inheritedRequirements[identity] = publication.requiredTags
            }
        }
        for name in Self.secretTags(for: wallet) {
            let tag = Tag(domain: domain, name: name)
            guard var entry = Self.entries[tag], let observed = try value(for: name),
                  observed == entry.visible else { continue }
            entry.revisions.append(Revision(owner: owner, value: observed, state: .pending))
            touched.insert(tag)
            Self.entries[tag] = entry
        }
    }

    func publish(_ wallet: MetaAccountModel, replacing previous: MetaAccountModel?) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let allowed = Self.secretTags(for: wallet)
        let discarded = Set(touched.filter { !written.contains($0) && !allowed.contains($0.name) })
        // A replacement may no longer reference an old provisional chain account.
        // Its temporary read lease must not turn unrelated keys into orphaned durable data.
        try rollback(discarded)
        touched.subtract(discarded)
        let previousIdentities = Set(previous.map { Self.secretTagGroups(for: $0).keys.map { $0 } } ?? [])
        for (identity, tags) in Self.secretTagGroups(for: wallet) {
            let inherited = inheritedRequirements[identity] ?? []
            let newlyIssued = previousIdentities.contains(identity) ? Set<String>() : Set(touched.map(\.name))
            let required = inherited.union(newlyIssued).intersection(tags)
            guard !required.isEmpty else { continue }
            Self.publications[PublicationKey(domain: domain, identity: identity)] = Publication(
                store: keystore, requiredTags: required
            )
        }
        // Drop expired injected-store records without retaining test/application stores.
        Self.publications = Self.publications.filter { $0.key.domain == .system || $0.value.store != nil }
    }

    private static func secretTags(for wallet: MetaAccountModel) -> Set<String> {
        Set(secretTagGroups(for: wallet).values.flatMap { $0 })
    }

    private static func secretTagGroups(for wallet: MetaAccountModel) -> [AccountIdentity: Set<String>] {
        let metaId = wallet.metaId
        let entropy = KeystoreTagV2.entropyTagForMetaId(metaId)
        let rootSeed = KeystoreTagV2.substrateSeedTagForMetaId(metaId)
        let bridge = KeystoreTagV2.universalWalletSecretSourceTagForMetaId(metaId)
        var groups: [AccountIdentity: Set<String>] = [:]
        if wallet.substratePublicKey != nil || wallet.substrateAccountId != nil {
            groups[.substrate(metaId)] = [entropy, rootSeed, bridge,
                                          KeystoreTagV2.substrateSecretKeyTagForMetaId(metaId),
                                          KeystoreTagV2.substrateDerivationTagForMetaId(metaId)]
        }
        if wallet.ethereumPublicKey != nil || wallet.ethereumAddress != nil {
            groups[.ethereum(metaId)] = [entropy,
                                         KeystoreTagV2.ethereumSecretKeyTagForMetaId(metaId),
                                         KeystoreTagV2.ethereumDerivationTagForMetaId(metaId),
                                         KeystoreTagV2.ethereumSeedTagForMetaId(metaId)]
        }
        if wallet.legacyTonAccount != nil {
            groups[.ton(metaId)] = [entropy, KeystoreTagV2.tonSecretKeyTagForMetaId(metaId)]
        }
        for account in wallet.chainAccounts {
            let accountId = account.accountId
            var tags: Set<String> = [
                KeystoreTagV2.substrateSecretKeyTagForMetaId(metaId, accountId: accountId),
                KeystoreTagV2.ethereumSecretKeyTagForMetaId(metaId, accountId: accountId),
                KeystoreTagV2.tonSecretKeyTagForMetaId(metaId, accountId: accountId),
                KeystoreTagV2.entropyTagForMetaId(metaId, accountId: accountId),
                KeystoreTagV2.substrateDerivationTagForMetaId(metaId, accountId: accountId),
                KeystoreTagV2.ethereumDerivationTagForMetaId(metaId, accountId: accountId),
                KeystoreTagV2.substrateSeedTagForMetaId(metaId, accountId: accountId),
                KeystoreTagV2.ethereumSeedTagForMetaId(metaId, accountId: accountId)
            ]
            if UniversalWalletRegistry.bitcoinNetwork(for: account.chainId) != nil ||
                UniversalWalletChainAccountSupport.chainId(account.chainId, matches: UniversalWalletRegistry.solanaMainnet.chainId) ||
                UniversalWalletChainAccountSupport.chainId(account.chainId, matches: UniversalWalletRegistry.taira.chainId) {
                tags.formUnion([entropy, rootSeed, bridge])
            }
            groups[.chain(metaId, accountId), default: []].formUnion(tags)
        }
        return groups
    }

    func addKey(_ key: Data, with identifier: String) throws {
        try write(key, tag: identifier, updating: false)
    }

    func updateKey(_ key: Data, with identifier: String) throws {
        try write(key, tag: identifier, updating: true)
    }

    func fetchKey(for identifier: String) throws -> Data {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return try keystore.fetchKey(for: identifier)
    }

    func checkKey(for identifier: String) throws -> Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return try keystore.checkKey(for: identifier)
    }

    func deleteKey(for _: String) throws {
        // Import plans only add/update. Arbitrary deletes must not bypass revision ownership.
        throw KeystoreError.unexpectedFail
    }

    func commit() {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard state == .pending else { return }
        state = .committed
        for tag in touched {
            guard var entry = Self.entries[tag] else { continue }
            for index in entry.revisions.indices where entry.revisions[index].owner == owner {
                entry.revisions[index].state = .committed
            }
            Self.retainOrFinish(entry, for: tag)
        }
    }

    func rollback() throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard state != .committed else { return }
        state = .rolledBack
        try rollback(touched)
    }

    private func rollback(_ tags: Set<Tag>) throws {
        var firstError: Error?
        for tag in tags.sorted(by: { $0.name < $1.name }) {
            guard var entry = Self.entries[tag], entry.revisions.contains(where: { $0.owner == owner }) else { continue }
            for index in entry.revisions.indices where entry.revisions[index].owner == owner {
                entry.revisions[index].state = .rolledBack
            }
            Self.entries[tag] = entry
            do {
                let observed = try value(for: tag.name)
                let desired = entry.desired
                guard observed == entry.visible || observed == desired else {
                    // A different observed write owns the current bytes.
                    Self.entries.removeValue(forKey: tag)
                    continue
                }
                if observed != desired {
                    if let desired {
                        try keystore.saveKey(desired, with: tag.name)
                    } else {
                        try keystore.deleteKeyIfExists(for: tag.name)
                    }
                }
                entry.visible = desired
                Self.retainOrFinish(entry, for: tag)
            } catch {
                // Retain the revision for an explicit retry; do not call failed cleanup success.
                if firstError == nil {
                    firstError = error
                }
            }
        }
        if let firstError {
            throw firstError
        }
    }

    deinit {
        do { try rollback() }
        catch { Logger.shared.error("Import key rollback failed after owner release: \(error.localizedDescription)") }
    }
}

final class PersistenceBoundImportOperation: BaseOperation<MetaAccountModel>, PersistenceBoundKeychainOperation {
    private let transaction: ImportKeychainTransaction
    private let body: (KeystoreProtocol) throws -> MetaAccountModel
    private let previous: MetaAccountModel?

    init(
        keystore: KeystoreProtocol,
        replacing previous: MetaAccountModel? = nil,
        body: @escaping (KeystoreProtocol) throws -> MetaAccountModel
    ) {
        self.previous = previous
        transaction = ImportKeychainTransaction(keystore: keystore)
        self.body = body
        super.init()
    }

    override func main() {
        super.main()
        guard !isCancelled, result == nil else { return }
        do {
            if let previous {
                try transaction.acquireDependencies(of: previous)
            }
            let account = try body(transaction)
            guard !isCancelled else { throw BaseOperationError.parentOperationCancelled }
            try transaction.publish(account, replacing: previous)
            result = .success(account)
        } catch {
            do { try transaction.rollback(); result = .failure(error) }
            catch { result = .failure(error) }
        }
    }

    func commitKeychainChanges() {
        guard case .success? = result else { return }
        transaction.commit()
    }

    func rollbackKeychainChanges() throws {
        try transaction.rollback()
    }
}

final class MetaAccountOperationFactory {
    private struct AccountQuery {
        let publicKey: Data
        let privateKey: Data
        let address: Data
        let seed: Data
    }

    private enum SeedSource {
        case mnemonic(IRMnemonicProtocol)
        case seed(Data)
    }

    private let keystore: KeystoreProtocol

    init(keystore: KeystoreProtocol) {
        self.keystore = keystore
    }

    /// Reuses the released import derivation recipe without writing Keychain or Core Data.
    /// A portable backup may only advertise mnemonic export if this reproduces
    /// the persisted public key for the exact captured entropy and path.
    func publicKeyForExportEntropy(
        _ entropy: Data,
        derivationPath: String,
        cryptoType: CryptoType,
        ethereumBased: Bool
    ) throws -> Data {
        let mnemonic = try IRMnemonicCreator().mnemonic(fromEntropy: entropy)
        return try getQuery(
            seedSource: .mnemonic(mnemonic), derivationPath: derivationPath,
            cryptoType: cryptoType, ethereumBased: ethereumBased
        ).publicKey
    }

    /// Reuses the released raw-seed import recipe without writing Keychain or Core Data.
    /// A stored seed may only be shown for export if this reproduces the persisted
    /// public key of the account it is shown for.
    func publicKeyForExportSeed(
        _ seed: Data,
        derivationPath: String,
        cryptoType: CryptoType,
        ethereumBased: Bool
    ) throws -> Data {
        try getQuery(
            seedSource: .seed(seed), derivationPath: derivationPath,
            cryptoType: cryptoType, ethereumBased: ethereumBased
        ).publicKey
    }

    /// The raw Substrate seed the released mnemonic import stores for this entropy and
    /// path, with the public key it produces. Nothing is written.
    func exportSeedForEntropy(
        _ entropy: Data,
        derivationPath: String,
        cryptoType: CryptoType
    ) throws -> (seed: Data, publicKey: Data) {
        let mnemonic = try IRMnemonicCreator().mnemonic(fromEntropy: entropy)
        let query = try getQuery(
            seedSource: .mnemonic(mnemonic), derivationPath: derivationPath,
            cryptoType: cryptoType, ethereumBased: false
        )

        return (query.seed, query.publicKey)
    }
}

private extension MetaAccountOperationFactory {
    func keychainBoundOperation(
        replacing previous: MetaAccountModel? = nil,
        _ body: @escaping (MetaAccountOperationFactory) throws -> MetaAccountModel
    ) -> BaseOperation<MetaAccountModel> {
        PersistenceBoundImportOperation(keystore: keystore, replacing: previous) { transactionalStore in
            try body(MetaAccountOperationFactory(keystore: transactionalStore))
        }
    }

    func universalRootRecoveryOperation(
        wallet: MetaAccountModel, entropy: Data,
        body: @escaping () throws -> MetaAccountModel
    ) -> BaseOperation<MetaAccountModel> {
        PersistenceBoundImportOperation(keystore: keystore, replacing: wallet) { transactionalStore in
            let recovered = try body()
            try transactionalStore.saveKey(entropy, with: KeystoreTagV2.entropyTagForMetaId(wallet.metaId))
            return recovered
        }
    }

    // MARK: - Factory functions

    func createKeypairFactory(_ cryptoType: CryptoType, isEthereumBased: Bool) -> KeypairFactoryProtocol {
        if isEthereumBased {
            return BIP32KeypairFactory()
        } else {
            switch cryptoType {
            case .sr25519:
                return SR25519KeypairFactory()
            case .ed25519:
                return Ed25519KeypairFactory()
            case .ecdsa:
                return EcdsaKeypairFactory()
            }
        }
    }

    // MARK: - Derivation functions

    func getJunctionResult(
        from derivationPath: String,
        ethereumBased: Bool
    ) throws -> JunctionResult? {
        guard !derivationPath.isEmpty else { return nil }

        let junctionFactory = ethereumBased ?
            BIP32JunctionFactory() : SubstrateJunctionFactory()

        return try junctionFactory.parse(path: derivationPath)
    }

    func deriveSeed(
        from mnemonic: String,
        password: String,
        ethereumBased: Bool
    ) throws -> SeedFactoryResult {
        let seedFactory: SeedFactoryProtocol = ethereumBased ?
            BIP32SeedFactory() : SeedFactory()

        return try seedFactory.deriveSeed(from: mnemonic, password: password)
    }

    // MARK: - Save functions

    func saveSecretKey(
        _ secretKey: Data,
        metaId: String,
        accountId: AccountId? = nil,
        ethereumBased: Bool
    ) throws {
        let tag = ethereumBased ?
            KeystoreTagV2.ethereumSecretKeyTagForMetaId(metaId, accountId: accountId) :
            KeystoreTagV2.substrateSecretKeyTagForMetaId(metaId, accountId: accountId)

        try keystore.saveKey(secretKey, with: tag)
    }

    func saveEntropy(
        _ entropy: Data,
        metaId: String,
        accountId: AccountId? = nil
    ) throws {
        let tag = KeystoreTagV2.entropyTagForMetaId(metaId, accountId: accountId)
        try keystore.saveKey(entropy, with: tag)
    }

    func saveDerivationPath(
        _ derivationPath: String,
        metaId: String,
        accountId: AccountId? = nil,
        ethereumBased: Bool
    ) throws {
        guard !derivationPath.isEmpty,
              let derivationPathData = derivationPath.asSecretData()
        else { return }

        let tag = ethereumBased ?
            KeystoreTagV2.ethereumDerivationTagForMetaId(metaId, accountId: accountId) :
            KeystoreTagV2.substrateDerivationTagForMetaId(metaId, accountId: accountId)

        try keystore.saveKey(derivationPathData, with: tag)
    }

    func saveSeed(
        _ seed: Data,
        metaId: String,
        accountId: AccountId? = nil,
        ethereumBased: Bool
    ) throws {
        let tag = ethereumBased ?
            KeystoreTagV2.ethereumSeedTagForMetaId(metaId, accountId: accountId) :
            KeystoreTagV2.substrateSeedTagForMetaId(metaId, accountId: accountId)

        try keystore.saveKey(seed, with: tag)
    }

    func saveUniversalWalletSeedBridgeContract(metaId: String) throws {
        let tag = KeystoreTagV2.universalWalletSecretSourceTagForMetaId(metaId)
        try keystore.saveKey(
            Data(UniversalWalletSeedBridge.contract.utf8),
            with: tag
        )
    }

    // MARK: - Meta account generation function

    private func generateKeypair(
        from seed: Data,
        chaincodes: [Chaincode],
        cryptoType: CryptoType,
        isEthereum: Bool,
        seedSource: SeedSource? = nil
    ) throws -> (publicKey: Data, secretKey: Data) {
        let keypairFactory = createKeypairFactory(cryptoType, isEthereumBased: isEthereum)

        let keypair = try keypairFactory.createKeypairFromSeed(
            seed,
            chaincodeList: chaincodes
        )

        if isEthereum, let seedSource = seedSource, case SeedSource.seed = seedSource {
            let privateKey = try SECPrivateKey(rawData: seed)

            return try (
                publicKey: SECKeyFactory().derive(fromPrivateKey: privateKey).publicKey().rawData(),
                secretKey: seed
            )

        } else if cryptoType == .sr25519 || isEthereum {
            return (
                publicKey: keypair.publicKey().rawData(),
                secretKey: keypair.privateKey().rawData()
            )
        } else {
            guard let factory = keypairFactory as? DerivableSeedFactoryProtocol else {
                throw AccountOperationFactoryError.keypairFactoryFailure
            }

            let secretKey = try factory.deriveChildSeedFromParent(seed, chaincodeList: chaincodes)
            return (
                publicKey: keypair.publicKey().rawData(),
                secretKey: secretKey
            )
        }
    }

    private func getQuery(
        seedSource: SeedSource,
        derivationPath: String,
        cryptoType: CryptoType,
        ethereumBased: Bool
    ) throws -> AccountQuery {
        let junctionResult = try getJunctionResult(
            from: derivationPath,
            ethereumBased: ethereumBased
        )

        let password = junctionResult?.password ?? ""
        let chaincodes = junctionResult?.chaincodes ?? []

        var seed: Data
        switch seedSource {
        case let .mnemonic(mnemonic):
            let seedResult = try deriveSeed(
                from: mnemonic.toString(),
                password: password,
                ethereumBased: ethereumBased
            )

            seed = ethereumBased ? seedResult.seed : seedResult.seed.miniSeed
        case let .seed(data):
            seed = data
        }

        let keypair = try generateKeypair(
            from: seed,
            chaincodes: chaincodes,
            cryptoType: cryptoType,
            isEthereum: ethereumBased,
            seedSource: seedSource
        )

        let address = ethereumBased
            ? try keypair.publicKey.ethereumAddressFromPublicKey()
            : try keypair.publicKey.publicKeyToAccountId()

        return AccountQuery(
            publicKey: keypair.publicKey,
            privateKey: keypair.secretKey,
            address: address,
            seed: seed
        )
    }

    func isUniversalRootManagedChain(_ chainId: ChainModel.Id) -> Bool {
        UniversalWalletRegistry.bitcoinNetwork(for: chainId) != nil ||
            UniversalWalletChainAccountSupport.chainId(
                chainId,
                matches: UniversalWalletRegistry.taira.chainId
            ) ||
            UniversalWalletChainAccountSupport.chainId(
                chainId,
                matches: UniversalWalletRegistry.solanaMainnet.chainId
            )
    }

    func recoverUniversalRootAccounts(
        for wallet: MetaAccountModel,
        mnemonic: IRMnemonicProtocol
    ) throws -> MetaAccountModel {
        guard let substrateCryptoType = CryptoType(rawValue: wallet.substrateCryptoType) else {
            throw UniversalWalletRootRecoveryError.unsupportedWalletIdentity
        }

        let substrateDerivationPath = try keystore.fetchDeriviationForAddress(
            KeystoreTagV2.substrateDerivationTagForMetaId(wallet.metaId)
        ) ?? ""
        let substrateQuery = try getQuery(
            seedSource: .mnemonic(mnemonic),
            derivationPath: substrateDerivationPath,
            cryptoType: substrateCryptoType,
            ethereumBased: false
        )
        guard substrateQuery.publicKey == wallet.substratePublicKey,
              substrateQuery.address == wallet.substrateAccountId else {
            throw UniversalWalletRootRecoveryError.phraseDoesNotMatchWallet
        }

        if wallet.ethereumPublicKey != nil || wallet.ethereumAddress != nil {
            let ethereumDerivationPath = try keystore.fetchDeriviationForAddress(
                KeystoreTagV2.ethereumDerivationTagForMetaId(wallet.metaId)
            ) ?? DerivationPathConstants.defaultEthereum
            let ethereumQuery = try getQuery(
                seedSource: .mnemonic(mnemonic),
                derivationPath: ethereumDerivationPath,
                cryptoType: .ecdsa,
                ethereumBased: true
            )

            if let ethereumPublicKey = wallet.ethereumPublicKey,
               ethereumQuery.publicKey != ethereumPublicKey {
                throw UniversalWalletRootRecoveryError.phraseDoesNotMatchWallet
            }
            if let ethereumAddress = wallet.ethereumAddress,
               ethereumQuery.address != ethereumAddress {
                throw UniversalWalletRootRecoveryError.phraseDoesNotMatchWallet
            }
        }

        return try UniversalWalletAccountProvisioning.addingAppOwnedAccounts(
            to: wallet,
            mnemonic: mnemonic.toString()
        )
    }

    func createMetaAccount(
        name: String,
        substratePublicKey: Data,
        substrateCryptoType: CryptoType,
        ethereumPublicKey: Data?,
        isBackuped: Bool,
        defaultChainId: ChainModel.Id? = nil,
        chainAccounts: Set<ChainAccountModel> = []
    ) throws -> MetaAccountModel {
        let substrateAccountId = try substratePublicKey.publicKeyToAccountId()
        let ethereumAddress = try ethereumPublicKey?.ethereumAddressFromPublicKey()

        return MetaAccountModel(
            metaId: UUID().uuidString,
            name: name,
            substrateAccountId: substrateAccountId,
            substrateCryptoType: substrateCryptoType.rawValue,
            substratePublicKey: substratePublicKey,
            ethereumAddress: ethereumAddress,
            ethereumPublicKey: ethereumPublicKey,
            chainAccounts: chainAccounts,
            assetKeysOrder: nil,
            canExportEthereumMnemonic: true,
            unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: defaultChainId,
            assetsVisibility: [],
            hasBackup: isBackuped,
            favouriteChainIds: []
        )
    }
}

// MARK: - MetaAccountOperationFactoryProtocol

extension MetaAccountOperationFactory: MetaAccountOperationFactoryProtocol {
    func newMetaAccountOperation(
        request: MetaAccountImportMnemonicRequest,
        isBackuped: Bool
    ) -> BaseOperation<MetaAccountModel> {
        if let native = request.mnemonic as? LegacyTonMnemonic {
            return LegacyTonAccountImportOperation(
                keystore: keystore, phrase: native.toString(),
                username: request.username, isBackuped: isBackuped, selectedPublicKey: native.importPublicKey
            )
        }
        return keychainBoundOperation { factory in
            let substrateQuery = try factory.getQuery(
                seedSource: .mnemonic(request.mnemonic),
                derivationPath: request.substrateDerivationPath,
                cryptoType: request.cryptoType,
                ethereumBased: false
            )

            let ethereumQuery = try factory.getQuery(
                seedSource: .mnemonic(request.mnemonic),
                derivationPath: request.ethereumDerivationPath,
                cryptoType: .ecdsa,
                ethereumBased: true
            )

            let bitcoinAccount = try BitcoinKeyDerivation.deriveAccount(
                mnemonic: request.mnemonic.toString(),
                network: .mainnet
            )
            let bitcoinChainAccount = ChainAccountModel(
                chainId: UniversalWalletRegistry.bitcoinMainnet.chainId,
                accountId: bitcoinAccount.publicKey,
                publicKey: bitcoinAccount.publicKey,
                cryptoType: CryptoType.ecdsa.rawValue,
                ethereumBased: false
            )
            let tairaAccount = try IrohaKeyDerivation.deriveAccount(
                mnemonic: request.mnemonic.toString()
            )
            let tairaChainAccount = ChainAccountModel(
                chainId: UniversalWalletRegistry.taira.chainId,
                accountId: tairaAccount.publicKey,
                publicKey: tairaAccount.publicKey,
                cryptoType: CryptoType.ed25519.rawValue,
                ethereumBased: false
            )

            let metaAccount = try factory.createMetaAccount(
                name: request.username,
                substratePublicKey: substrateQuery.publicKey,
                substrateCryptoType: request.cryptoType,
                ethereumPublicKey: ethereumQuery.publicKey,
                isBackuped: isBackuped,
                defaultChainId: request.defaultChainId,
                chainAccounts: [bitcoinChainAccount, tairaChainAccount]
            )

            let metaId = metaAccount.metaId

            try factory.saveSecretKey(substrateQuery.privateKey, metaId: metaId, ethereumBased: false)
            try factory.saveDerivationPath(request.substrateDerivationPath, metaId: metaId, ethereumBased: false)
            try factory.saveSeed(substrateQuery.seed, metaId: metaId, ethereumBased: false)

            try factory.saveSecretKey(ethereumQuery.privateKey, metaId: metaId, ethereumBased: true)
            try factory.saveDerivationPath(request.ethereumDerivationPath, metaId: metaId, ethereumBased: true)
            try factory.saveSeed(ethereumQuery.privateKey, metaId: metaId, ethereumBased: true)

            try factory.saveEntropy(request.mnemonic.entropy(), metaId: metaId)

            return metaAccount
        }
    }

    ///  We use seed vs seed.miniSeed for mnemonic. Check if it works for SeedRequest.
    func newMetaAccountOperation(
        request: MetaAccountImportSeedRequest,
        isBackuped: Bool
    ) -> BaseOperation<MetaAccountModel> {
        keychainBoundOperation { factory in
            let substrateSeed = try Data(hexStringSSF: request.substrateSeed)
            let substrateQuery = try factory.getQuery(
                seedSource: .seed(substrateSeed),
                derivationPath: request.substrateDerivationPath,
                cryptoType: request.cryptoType,
                ethereumBased: false
            )

            var ethereumQuery: AccountQuery?
            if let ethereumSeedString = request.ethereumSeed,
               let ethereumSeed = try? Data(hexStringSSF: ethereumSeedString),
               let ethereumDerivationPath = request.ethereumDerivationPath {
                ethereumQuery = try factory.getQuery(
                    seedSource: .seed(ethereumSeed),
                    derivationPath: ethereumDerivationPath,
                    cryptoType: .ecdsa,
                    ethereumBased: true
                )
            }

            let baseMetaAccount = try factory.createMetaAccount(
                name: request.username,
                substratePublicKey: substrateQuery.publicKey,
                substrateCryptoType: request.cryptoType,
                ethereumPublicKey: ethereumQuery?.publicKey,
                isBackuped: isBackuped
            )
            let appOwnedMnemonic = try UniversalWalletSeedBridge.mnemonic(
                fromWalletSeed: substrateQuery.seed
            )
            let metaAccount = try UniversalWalletAccountProvisioning.addingAppOwnedAccounts(
                to: baseMetaAccount,
                mnemonic: appOwnedMnemonic
            )

            let metaId = metaAccount.metaId

            try factory.saveSecretKey(substrateQuery.privateKey, metaId: metaId, ethereumBased: false)
            try factory.saveDerivationPath(request.substrateDerivationPath, metaId: metaId, ethereumBased: false)
            try factory.saveSeed(substrateQuery.seed, metaId: metaId, ethereumBased: false)

            if let query = ethereumQuery, let derivationPath = request.ethereumDerivationPath {
                try factory.saveSecretKey(query.privateKey, metaId: metaId, ethereumBased: true)
                try factory.saveDerivationPath(derivationPath, metaId: metaId, ethereumBased: true)
                try factory.saveSeed(query.privateKey, metaId: metaId, ethereumBased: true)
            }

            try factory.saveUniversalWalletSeedBridgeContract(metaId: metaId)

            return metaAccount
        }
    }

    func newMetaAccountOperation(
        request: MetaAccountImportKeystoreRequest,
        isBackuped: Bool
    ) -> BaseOperation<MetaAccountModel> {
        keychainBoundOperation { factory in
            let keystoreExtractor = KeystoreExtractor()

            guard let substrateData = request.substrateKeystore.data(using: .utf8) else {
                throw AccountOperationFactoryError.invalidKeystore
            }

            let substrateKeystoreDefinition = try JSONDecoder().decode(
                KeystoreDefinition.self,
                from: substrateData
            )

            guard let substrateKeystore = try? keystoreExtractor
                .extractFromDefinition(substrateKeystoreDefinition, password: request.substratePassword)
            else {
                throw AccountOperationFactoryError.decryption
            }

            let substratePublicKey: IRPublicKeyProtocol

            switch request.cryptoType {
            case .sr25519:
                substratePublicKey = try SNPublicKey(rawData: substrateKeystore.publicKeyData)
            case .ed25519:
                substratePublicKey = try EDPublicKey(rawData: substrateKeystore.publicKeyData)
            case .ecdsa:
                substratePublicKey = try SECPublicKey(rawData: substrateKeystore.publicKeyData)
            }

            var ethereumKeystore: KeystoreData?
            var ethereumPublicKey: IRPublicKeyProtocol?
            var ethereumAddress: Data?
            if let ethereumDataString = request.ethereumKeystore,
               let ethereumData = ethereumDataString.data(using: .utf8) {
                let ethereumKeystoreDefinition = try JSONDecoder().decode(
                    KeystoreDefinition.self,
                    from: ethereumData
                )

                ethereumKeystore = try? keystoreExtractor
                    .extractFromDefinition(ethereumKeystoreDefinition, password: request.ethereumPassword)
                guard let keystore = ethereumKeystore else {
                    throw AccountOperationFactoryError.decryption
                }

                if let privateKey = try? SECPrivateKey(rawData: keystore.secretKeyData) {
                    ethereumPublicKey = try SECKeyFactory().derive(fromPrivateKey: privateKey).publicKey()
                    ethereumAddress = try ethereumPublicKey?.rawData().ethereumAddressFromPublicKey()
                }
            }

            let metaId = UUID().uuidString
            let accountId = try substratePublicKey.rawData().publicKeyToAccountId()

            try factory.saveSecretKey(substrateKeystore.secretKeyData, metaId: metaId, ethereumBased: false)
            if let ethereumKeystore = ethereumKeystore {
                try factory.saveSecretKey(ethereumKeystore.secretKeyData, metaId: metaId, ethereumBased: true)
            }

            return MetaAccountModel(
                metaId: metaId,
                name: request.username,
                substrateAccountId: accountId,
                substrateCryptoType: request.cryptoType.rawValue,
                substratePublicKey: substratePublicKey.rawData(),
                ethereumAddress: ethereumAddress,
                ethereumPublicKey: ethereumPublicKey?.rawData(),
                chainAccounts: [],
                assetKeysOrder: nil,
                canExportEthereumMnemonic: true,
                unusedChainIds: nil,
                selectedCurrency: Currency.defaultCurrency(),
                networkManagmentFilter: nil,
                assetsVisibility: [],
                hasBackup: isBackuped,
                favouriteChainIds: []
            )
        }
    }

    func importChainAccountOperation(request: ChainAccountImportMnemonicRequest) -> BaseOperation<MetaAccountModel> {
        if let bitcoinNetwork = UniversalWalletRegistry.bitcoinNetwork(for: request.chainId) {
            return universalRootRecoveryOperation(
                wallet: request.meta,
                entropy: request.mnemonic.entropy()
            ) { [self] in
                guard bitcoinNetwork == UniversalWalletRegistry.bitcoinMainnet else {
                    throw AccountOperationFactoryError.unsupportedNetwork
                }
                return try recoverUniversalRootAccounts(
                    for: request.meta,
                    mnemonic: request.mnemonic
                )
            }
        }

        if UniversalWalletChainAccountSupport.chainId(
            request.chainId,
            matches: UniversalWalletRegistry.taira.chainId
        ) || UniversalWalletChainAccountSupport.chainId(
            request.chainId,
            matches: UniversalWalletRegistry.solanaMainnet.chainId
        ) {
            return universalRootRecoveryOperation(
                wallet: request.meta,
                entropy: request.mnemonic.entropy()
            ) { [self] in
                try recoverUniversalRootAccounts(
                    for: request.meta,
                    mnemonic: request.mnemonic
                )
            }
        }

        return keychainBoundOperation(replacing: request.meta) { factory in
            let query = try factory.getQuery(
                seedSource: .mnemonic(request.mnemonic),
                derivationPath: request.derivationPath,
                cryptoType: request.cryptoType,
                ethereumBased: request.isEthereum
            )

            let metaId = request.meta.metaId
            let accountId = request.isEthereum ?
                try query.publicKey.ethereumAddressFromPublicKey() : try query.publicKey.publicKeyToAccountId()

            try factory.saveSecretKey(
                query.privateKey,
                metaId: metaId,
                accountId: accountId,
                ethereumBased: request.isEthereum
            )

            try factory.saveDerivationPath(
                request.derivationPath,
                metaId: metaId,
                accountId: accountId,
                ethereumBased: request.isEthereum
            )

            try factory.saveSeed(query.seed, metaId: metaId, accountId: accountId, ethereumBased: request.isEthereum)
            try factory.saveEntropy(request.mnemonic.entropy(), metaId: metaId, accountId: accountId)

            let chainAccount = ChainAccountModel(
                chainId: request.chainId,
                accountId: accountId,
                publicKey: query.publicKey,
                cryptoType: request.cryptoType.rawValue,
                ethereumBased: request.isEthereum
            )

            return request.meta.insertingChainAccount(chainAccount)
        }
    }

    func importChainAccountOperation(request: ChainAccountImportSeedRequest) -> BaseOperation<MetaAccountModel> {
        keychainBoundOperation(replacing: request.meta) { factory in
            guard !factory.isUniversalRootManagedChain(request.chainId) else {
                throw AccountOperationFactoryError.unsupportedNetwork
            }

            let seed = try Data(hexStringSSF: request.seed)
            let query = try factory.getQuery(
                seedSource: .seed(seed),
                derivationPath: request.derivationPath,
                cryptoType: request.cryptoType,
                ethereumBased: request.isEthereum
            )
            let accountId = request.isEthereum ?
                try query.publicKey.ethereumAddressFromPublicKey() : try query.publicKey.publicKeyToAccountId()
            let metaId = request.meta.metaId

            try factory.saveSecretKey(
                query.privateKey,
                metaId: metaId,
                accountId: accountId,
                ethereumBased: request.isEthereum
            )

            try factory.saveDerivationPath(
                request.derivationPath,
                metaId: metaId,
                accountId: accountId,
                ethereumBased: request.isEthereum
            )

            try factory.saveSeed(seed, metaId: metaId, accountId: accountId, ethereumBased: request.isEthereum)

            let chainAccount = ChainAccountModel(
                chainId: request.chainId,
                accountId: accountId,
                publicKey: query.publicKey,
                cryptoType: request.cryptoType.rawValue,
                ethereumBased: request.isEthereum
            )

            return request.meta.insertingChainAccount(chainAccount)
        }
    }

    func importChainAccountOperation(request: ChainAccountImportKeystoreRequest) -> BaseOperation<MetaAccountModel> {
        keychainBoundOperation(replacing: request.meta) { factory in
            guard !factory.isUniversalRootManagedChain(request.chainId) else {
                throw AccountOperationFactoryError.unsupportedNetwork
            }

            let keystoreExtractor = KeystoreExtractor()

            guard let data = request.keystore.data(using: .utf8) else {
                throw AccountOperationFactoryError.invalidKeystore
            }

            let keystoreDefinition = try JSONDecoder().decode(
                KeystoreDefinition.self,
                from: data
            )

            guard let keystore = try? keystoreExtractor
                .extractFromDefinition(keystoreDefinition, password: request.password)
            else {
                throw AccountOperationFactoryError.decryption
            }

            let publicKey: IRPublicKeyProtocol
            if request.isEthereum {
                if let privateKey = try? SECPrivateKey(rawData: keystore.secretKeyData) {
                    publicKey = try SECKeyFactory().derive(fromPrivateKey: privateKey).publicKey()
                } else {
                    throw AccountOperationFactoryError.decryption
                }
            } else {
                switch request.cryptoType {
                case .sr25519:
                    publicKey = try SNPublicKey(rawData: keystore.publicKeyData)
                case .ed25519:
                    publicKey = try EDPublicKey(rawData: keystore.publicKeyData)
                case .ecdsa:
                    publicKey = try SECPublicKey(rawData: keystore.publicKeyData)
                }
            }
            let accountId = request.isEthereum ?
                try publicKey.rawData().ethereumAddressFromPublicKey() : try publicKey.rawData().publicKeyToAccountId()

            try factory.saveSecretKey(
                keystore.secretKeyData,
                metaId: request.meta.metaId,
                accountId: accountId,
                ethereumBased: request.isEthereum
            )

            let chainAccount = ChainAccountModel(
                chainId: request.chainId,
                accountId: accountId,
                publicKey: publicKey.rawData(),
                cryptoType: request.cryptoType.rawValue,
                ethereumBased: request.isEthereum
            )

            return request.meta.insertingChainAccount(chainAccount)
        }
    }
}
