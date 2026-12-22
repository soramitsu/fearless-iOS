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

/// What one network's own account can be exported from. Its words and its seed share one path.
struct ChainAccountSources: Equatable {
    enum Source: Equatable { case entropy(Data), seed(Data) }

    let entropy: Data?
    let derivationPath: String?
    let seed: Data?

    /// What is stored after an import of an account that `previous` may already belong to.
    ///
    /// Words come with their own path and seed, so all three replace what was there. A raw seed brings
    /// no words: writing its path next to the stored words would leave words that no longer open the
    /// account. So when the stored words or seed open the account and the imported path is another one,
    /// the stored items stay as they are; they open the very account that was imported.
    func stored(over previous: ChainAccountSources, opens: (Source, String) -> Bool) -> ChainAccountSources {
        if entropy == nil, previous.path != path, previous.opensAccount(opens) {
            return previous
        }
        return ChainAccountSources(
            entropy: entropy,
            derivationPath: path.isEmpty ? nil : path,
            seed: seed
        )
    }

    private var path: String { derivationPath ?? "" }

    /// The readers also try the stored items without a path (`VerifiedSeedExportReader`).
    private func opensAccount(_ opens: (Source, String) -> Bool) -> Bool {
        let sources = [entropy.map(Source.entropy), seed.map(Source.seed)].compactMap { $0 }
        return sources.contains { opens($0, path) || opens($0, "") }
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
    private let watchedAccounts: UniversalWalletWatchedAccountsStore
    /// What the user just typed in or confirmed word by word: the items it covers may later move to
    /// storage that removing the device passcode erases (`ProtectedKeychainRecoveryEvidence`).
    private let recoveryEvidence: ProtectedKeychainRecoveryEvidence

    init(
        keystore: KeystoreProtocol,
        watchedAccounts: UniversalWalletWatchedAccountsStore = UniversalWalletWatchedAccountsStore(),
        recoveryEvidence: ProtectedKeychainRecoveryEvidence = .shared
    ) {
        self.keystore = keystore
        self.watchedAccounts = watchedAccounts
        self.recoveryEvidence = recoveryEvidence
    }

    /// Reuses the released import derivation recipe without writing Keychain or Core Data.
    /// A portable backup may only advertise mnemonic export if this reproduces
    /// the persisted public key for the exact captured entropy and path.
    func publicKeyForExportEntropy(
        _ entropy: Data,
        derivationPath: String,
        cryptoType: CryptoType,
        ethereumBased: Bool,
        passwordRule: SubstratePasswordRule = .nfkd
    ) throws -> Data {
        let mnemonic = try IRMnemonicCreator().mnemonic(fromEntropy: entropy)
        return try getQuery(
            seedSource: .mnemonic(mnemonic), derivationPath: derivationPath,
            cryptoType: cryptoType, ethereumBased: ethereumBased, passwordRule: passwordRule
        ).publicKey
    }

    /// The root items the released mnemonic import writes for `entropy` and these paths, by tag
    /// suffix (`newMetaAccountOperation(request: MetaAccountImportMnemonicRequest)`). A
    /// recovery-phrase check compares the stored items with these byte for byte.
    func rootItemsForMnemonicImport(
        entropy: Data,
        substratePath: String,
        ethereumPath: String,
        cryptoType: CryptoType
    ) throws -> [String: Data] {
        let mnemonic = try IRMnemonicCreator().mnemonic(fromEntropy: entropy)
        let substrate = try getQuery(
            seedSource: .mnemonic(mnemonic), derivationPath: substratePath,
            cryptoType: cryptoType, ethereumBased: false
        )
        let ethereum = try getQuery(
            seedSource: .mnemonic(mnemonic), derivationPath: ethereumPath,
            cryptoType: .ecdsa, ethereumBased: true
        )
        var items: [String: Data] = [
            "-entropy": entropy,
            "-substrateSecretKey": substrate.privateKey,
            "-substrateSeed": substrate.seed,
            "-ethereumSecretKey": ethereum.privateKey,
            "-ethereumSeed": ethereum.privateKey
        ]
        if !substratePath.isEmpty {
            items["-substrateDeriv"] = Data(substratePath.utf8)
        }
        if !ethereumPath.isEmpty {
            items["-ethereumDeriv"] = Data(ethereumPath.utf8)
        }
        return items
    }

    /// True when the entropy and path re-derive `publicKey` under one of the rules that read the
    /// path's password differently (SubstratePasswordRule): an import may have opened the account
    /// an earlier browser extension made.
    func entropyReproducesPublicKey(
        _ entropy: Data,
        derivationPath: String,
        cryptoType: CryptoType,
        publicKey: Data
    ) throws -> Bool {
        try SubstratePasswordRule.distinctRules(forSubstrateDerivationPath: derivationPath).contains { rule in
            try publicKeyForExportEntropy(
                entropy, derivationPath: derivationPath, cryptoType: cryptoType,
                ethereumBased: false, passwordRule: rule
            ) == publicKey
        }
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
        cryptoType: CryptoType,
        passwordRule: SubstratePasswordRule = .nfkd
    ) throws -> (seed: Data, publicKey: Data) {
        let mnemonic = try IRMnemonicCreator().mnemonic(fromEntropy: entropy)
        let query = try getQuery(
            seedSource: .mnemonic(mnemonic), derivationPath: derivationPath,
            cryptoType: cryptoType, ethereumBased: false, passwordRule: passwordRule
        )

        return (query.seed, query.publicKey)
    }
}

private extension MetaAccountOperationFactory {
    func keychainBoundOperation(
        replacing previous: MetaAccountModel? = nil,
        _ body: @escaping (MetaAccountOperationFactory) throws -> MetaAccountModel
    ) -> BaseOperation<MetaAccountModel> {
        let watchedAccounts = watchedAccounts
        let recoveryEvidence = recoveryEvidence
        return PersistenceBoundImportOperation(keystore: keystore, replacing: previous) { transactionalStore in
            try body(MetaAccountOperationFactory(
                keystore: transactionalStore,
                watchedAccounts: watchedAccounts,
                recoveryEvidence: recoveryEvidence
            ))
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

    /// Stores the words, path and seed one network's own account was just imported from. The wallet may
    /// already hold that account from another import (`ChainAccountSources.stored(over:opens:)`).
    ///
    /// The items are written so that a process that dies on the way leaves the account's words or its
    /// seed usable, and whatever stays is written again as it is: this import then owns it too, and
    /// the rollback of an earlier import that wrote it first cannot take it away.
    private func saveChainAccountSources(
        _ imported: ChainAccountSources,
        metaId: String,
        accountId: AccountId,
        publicKey: Data,
        cryptoType: CryptoType,
        ethereumBased: Bool
    ) throws {
        let entropyTag = KeystoreTagV2.entropyTagForMetaId(metaId, accountId: accountId)
        let pathTag = ethereumBased ?
            KeystoreTagV2.ethereumDerivationTagForMetaId(metaId, accountId: accountId) :
            KeystoreTagV2.substrateDerivationTagForMetaId(metaId, accountId: accountId)
        let seedTag = ethereumBased ?
            KeystoreTagV2.ethereumSeedTagForMetaId(metaId, accountId: accountId) :
            KeystoreTagV2.substrateSeedTagForMetaId(metaId, accountId: accountId)
        let previous = try ChainAccountSources(
            entropy: keystore.loadIfKeyExists(entropyTag),
            derivationPath: keystore.fetchDeriviationForAddress(pathTag),
            seed: keystore.loadIfKeyExists(seedTag)
        )
        let sources = imported.stored(over: previous) { source, path in
            opens(source, path: path, publicKey: publicKey, cryptoType: cryptoType, ethereumBased: ethereumBased)
        }

        if let entropy = sources.entropy {
            try keystore.saveKey(entropy, with: entropyTag)
        }
        if let path = sources.derivationPath, let data = path.asSecretData() {
            try keystore.saveKey(data, with: pathTag)
        }
        if let seed = sources.seed {
            try keystore.saveKey(seed, with: seedTag)
        }
    }

    /// Whether a stored source opens the account, by the recipes of the export readers. The seed of an
    /// Ethereum account is its key itself, which no path can spoil, so it never decides what stays, and
    /// Ethereum words are only ever shown with a path.
    private func opens(
        _ source: ChainAccountSources.Source,
        path: String,
        publicKey: Data,
        cryptoType: CryptoType,
        ethereumBased: Bool
    ) -> Bool {
        switch source {
        case let .entropy(entropy) where ethereumBased:
            return !path.isEmpty && (try? publicKeyForExportEntropy(
                entropy, derivationPath: path, cryptoType: .ecdsa, ethereumBased: true
            )) == publicKey
        case let .entropy(entropy):
            return (try? entropyReproducesPublicKey(
                entropy, derivationPath: path, cryptoType: cryptoType, publicKey: publicKey
            )) == true
        case let .seed(seed):
            return !ethereumBased && (try? publicKeyForExportSeed(
                seed, derivationPath: path, cryptoType: cryptoType, ethereumBased: false
            )) == publicKey
        }
    }

    /// The key of a keystore file and the public key of the account it opens. The file names its
    /// public key next to its secret and nothing in it binds the two, so the secret has to prove that
    /// it signs for that account under the chosen key type. Otherwise the import would make an account
    /// nobody can sign for, or put a stranger's key in the place of the wallet's own.
    private func provenKey(
        fromKeystore json: String,
        password: String?,
        cryptoType: CryptoType,
        ethereumBased: Bool
    ) throws -> (publicKey: Data, secretKey: Data) {
        guard let data = json.data(using: .utf8) else {
            throw AccountOperationFactoryError.invalidKeystore
        }
        let definition = try JSONDecoder().decode(KeystoreDefinition.self, from: data)
        guard let keystore = try? KeystoreExtractor().extractFromDefinition(definition, password: password) else {
            throw AccountOperationFactoryError.decryption
        }

        let publicKey: Data
        if ethereumBased {
            guard let privateKey = try? SECPrivateKey(rawData: keystore.secretKeyData) else {
                throw AccountOperationFactoryError.decryption
            }
            // Not every 32 bytes are a key: zero, and the numbers from the curve's order on, open no account.
            guard let keypair = try? SECKeyFactory().derive(fromPrivateKey: privateKey) else {
                throw AccountOperationFactoryError.invalidKeystore
            }
            publicKey = keypair.publicKey().rawData()
        } else {
            publicKey = keystore.publicKeyData
        }
        guard AccountKeyProof.holds(
            secretKey: keystore.secretKeyData, publicKey: publicKey,
            cryptoType: cryptoType, ethereumBased: ethereumBased
        ) else {
            throw AccountOperationFactoryError.invalidKeystore
        }
        return (publicKey, keystore.secretKeyData)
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
        ethereumBased: Bool,
        passwordRule: SubstratePasswordRule = .nfkd
    ) throws -> AccountQuery {
        let junctionResult = try getJunctionResult(
            from: derivationPath,
            ethereumBased: ethereumBased
        )

        let password = junctionResult?.password ?? ""
        let chaincodes = junctionResult?.chaincodes ?? []

        var seed: Data
        switch seedSource {
        case let .mnemonic(mnemonic) where !ethereumBased && passwordRule != .nfkd:
            seed = try passwordRule.miniSeed(mnemonic: mnemonic, password: password)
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
            UniversalWalletRegistry.irohaNetwork(for: chainId) != nil ||
            UniversalWalletChainAccountSupport.chainId(
                chainId,
                matches: UniversalWalletRegistry.solanaMainnet.chainId
            )
    }

    /// True when the words re-derive the wallet's Substrate key. The wallet may have been imported
    /// with an earlier browser extension's reading of the path's password (SubstratePasswordRule).
    func substrateKeyMatches(
        wallet: MetaAccountModel,
        mnemonic: IRMnemonicProtocol,
        derivationPath: String,
        cryptoType: CryptoType
    ) throws -> Bool {
        try SubstratePasswordRule.distinctRules(forSubstrateDerivationPath: derivationPath).contains { rule in
            let query = try getQuery(
                seedSource: .mnemonic(mnemonic),
                derivationPath: derivationPath,
                cryptoType: cryptoType,
                ethereumBased: false,
                passwordRule: rule
            )
            return query.publicKey == wallet.substratePublicKey && query.address == wallet.substrateAccountId
        }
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
        guard try substrateKeyMatches(
            wallet: wallet, mnemonic: mnemonic,
            derivationPath: substrateDerivationPath, cryptoType: substrateCryptoType
        ) else {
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

        // Root recovery checks no funds, so a password wallet's missing networks keep the
        // accounts the words alone open until the wallet's notice switches them.
        return try UniversalWalletAccountProvisioning.addingAppOwnedAccounts(
            to: wallet,
            mnemonic: mnemonic.toString(),
            passphrase: UniversalWalletPassphrase.resolve(
                substrateDerivationPath: substrateDerivationPath,
                ethereumDerivationPath: try keystore.fetchDeriviationForAddress(
                    KeystoreTagV2.ethereumDerivationTagForMetaId(wallet.metaId)
                )
            )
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
                ethereumBased: false,
                passwordRule: request.substratePasswordRule
            )

            let ethereumQuery = try factory.getQuery(
                seedSource: .mnemonic(request.mnemonic),
                derivationPath: request.ethereumDerivationPath,
                cryptoType: .ecdsa,
                ethereumBased: true
            )

            let baseMetaAccount = try factory.createMetaAccount(
                name: request.username,
                substratePublicKey: substrateQuery.publicKey,
                substrateCryptoType: request.cryptoType,
                ethereumPublicKey: ethereumQuery.publicKey,
                isBackuped: isBackuped,
                defaultChainId: request.defaultChainId
            )
            let metaAccount = try UniversalWalletAccountProvisioning.addingMissingAppOwnedAccounts(
                to: baseMetaAccount,
                mnemonic: request.mnemonic.toString(),
                passphrase: request.universalWalletPassphrase,
                enrollment: request.universalWalletEnrollment
            )

            let metaId = metaAccount.metaId
            // The account each network of an imported password wallet did not get stays watched.
            factory.watchedAccounts.watch(
                request.universalWalletEnrollment.watchedAfterCheck(
                    Set(UniversalWalletSlot.allCases),
                    password: request.universalWalletPassphrase
                ),
                in: metaId
            )

            try factory.saveSecretKey(substrateQuery.privateKey, metaId: metaId, ethereumBased: false)
            try factory.saveDerivationPath(request.substrateDerivationPath, metaId: metaId, ethereumBased: false)
            try factory.saveSeed(substrateQuery.seed, metaId: metaId, ethereumBased: false)

            try factory.saveSecretKey(ethereumQuery.privateKey, metaId: metaId, ethereumBased: true)
            try factory.saveDerivationPath(request.ethereumDerivationPath, metaId: metaId, ethereumBased: true)
            try factory.saveSeed(ethereumQuery.privateKey, metaId: metaId, ethereumBased: true)

            try factory.saveEntropy(request.mnemonic.entropy(), metaId: metaId)
            if isBackuped {
                factory.recoveryEvidence.recordWrittenRootItems(walletId: metaId, keystore: factory.keystore)
            }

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

            // A key the user gave is imported or refused, never left out without a word.
            let ethereumQuery = try request.ethereumSeed.map { ethereumSeed in
                try factory.getQuery(
                    seedSource: .seed(Data(hexStringSSF: ethereumSeed)),
                    derivationPath: request.ethereumDerivationPath ?? "",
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

            if let query = ethereumQuery {
                try factory.saveSecretKey(query.privateKey, metaId: metaId, ethereumBased: true)
                try factory.saveDerivationPath(
                    request.ethereumDerivationPath ?? "", metaId: metaId, ethereumBased: true
                )
                try factory.saveSeed(query.privateKey, metaId: metaId, ethereumBased: true)
            }

            try factory.saveUniversalWalletSeedBridgeContract(metaId: metaId)

            if isBackuped {
                factory.recoveryEvidence.recordWrittenRootItems(walletId: metaId, keystore: factory.keystore)
            }

            return metaAccount
        }
    }

    func newMetaAccountOperation(
        request: MetaAccountImportKeystoreRequest,
        isBackuped: Bool
    ) -> BaseOperation<MetaAccountModel> {
        keychainBoundOperation { factory in
            let substrate = try factory.provenKey(
                fromKeystore: request.substrateKeystore, password: request.substratePassword,
                cryptoType: request.cryptoType, ethereumBased: false
            )
            let ethereum = try request.ethereumKeystore.map {
                try factory.provenKey(
                    fromKeystore: $0, password: request.ethereumPassword, cryptoType: .ecdsa, ethereumBased: true
                )
            }

            let metaId = UUID().uuidString
            let accountId = try substrate.publicKey.publicKeyToAccountId()
            let ethereumAddress = try ethereum?.publicKey.ethereumAddressFromPublicKey()

            try factory.saveSecretKey(substrate.secretKey, metaId: metaId, ethereumBased: false)
            if let ethereum {
                try factory.saveSecretKey(ethereum.secretKey, metaId: metaId, ethereumBased: true)
            }
            if isBackuped {
                factory.recoveryEvidence.recordWrittenRootItems(walletId: metaId, keystore: factory.keystore)
            }

            return MetaAccountModel(
                metaId: metaId,
                name: request.username,
                substrateAccountId: accountId,
                substrateCryptoType: request.cryptoType.rawValue,
                substratePublicKey: substrate.publicKey,
                ethereumAddress: ethereumAddress,
                ethereumPublicKey: ethereum?.publicKey,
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

        if UniversalWalletRegistry.irohaNetwork(for: request.chainId) != nil || UniversalWalletChainAccountSupport.chainId(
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
                ethereumBased: request.isEthereum,
                passwordRule: request.substratePasswordRule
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

            try factory.saveChainAccountSources(
                ChainAccountSources(
                    entropy: request.mnemonic.entropy(), derivationPath: request.derivationPath, seed: query.seed
                ),
                metaId: metaId, accountId: accountId, publicKey: query.publicKey,
                cryptoType: request.cryptoType, ethereumBased: request.isEthereum
            )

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

            try factory.saveChainAccountSources(
                ChainAccountSources(entropy: nil, derivationPath: request.derivationPath, seed: seed),
                metaId: metaId, accountId: accountId, publicKey: query.publicKey,
                cryptoType: request.cryptoType, ethereumBased: request.isEthereum
            )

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

            let key = try factory.provenKey(
                fromKeystore: request.keystore, password: request.password,
                cryptoType: request.cryptoType, ethereumBased: request.isEthereum
            )
            let accountId = request.isEthereum ?
                try key.publicKey.ethereumAddressFromPublicKey() : try key.publicKey.publicKeyToAccountId()

            try factory.saveSecretKey(
                key.secretKey,
                metaId: request.meta.metaId,
                accountId: accountId,
                ethereumBased: request.isEthereum
            )

            let chainAccount = ChainAccountModel(
                chainId: request.chainId,
                accountId: accountId,
                publicKey: key.publicKey,
                cryptoType: request.cryptoType.rawValue,
                ethereumBased: request.isEthereum
            )

            return request.meta.insertingChainAccount(chainAccount)
        }
    }
}
