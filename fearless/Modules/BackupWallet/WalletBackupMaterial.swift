import Foundation
import RobinHood
import SoraKeystore
import SSFCrypto
import SSFModels
import SSFUtils

/// Plaintext used only inside the authenticated backup file. Slot names are relative
/// to a wallet, never Keychain identifiers supplied by a file.
struct WalletBackupMaterial: Codable {
    private enum PayloadError: LocalizedError {
        case unsupported, storedAccounts
        var errorDescription: String? {
            switch self {
            case .unsupported:
                return NSLocalizedString("Choose a supported Fearless iOS wallet backup file.", comment: "")
            case .storedAccounts:
                return NSLocalizedString(
                    "This wallet has alternate or unreadable network accounts. " +
                        "Keep your existing backups and review the stored accounts in Wallets.",
                    comment: ""
                )
            }
        }
    }

    private let version: Int
    private let wallet: MetaAccountModel
    private let slots: [String: Data]

    static func capture(wallet: MetaAccountModel) throws -> Data {
        let repository = UserDataStorageFacade.shared.createRepository(
            filter: NSPredicate(format: "%K == %@", #keyPath(CDMetaAccount.metaId), wallet.metaId),
            sortDescriptors: [], mapper: AnyCoreDataMapper(MetaAccountSelectionMapper())
        )
        return try capture(wallet: wallet, keystore: Keychain()) {
            let operation = repository.fetchAllOperation(
                with: RepositoryFetchOptions(includesProperties: true, includesSubentities: true)
            )
            OperationQueue().addOperations([operation], waitUntilFinished: true)
            let rows = try operation.extractNoCancellableResultData()
            guard rows.count == 1 else { throw WalletBackupFileError.incompleteWallet }
            return rows[0]
        }
    }

    static func capture(
        wallet: MetaAccountModel, keystore: KeystoreProtocol, readProjection: () throws -> MetaAccountSelectionModel
    ) throws -> Data {
        let stored = try checkedWallet(in: readProjection(), matching: wallet)
        try validateIdentities(stored)
        let slots = try readSlots(for: stored, in: keystore)
        let material = Self(version: 1, wallet: stored, slots: slots)
        try material.validateStructure()
        _ = try material.verifiedCopy()
        // Recheck all allowed slots (including absent ones) and the stored chain rows.
        // A change during capture must never be reported as a successful backup.
        guard try readSlots(for: stored, in: keystore) == slots, try checkedWallet(
            in: readProjection(),
            matching: stored
        ) == stored else {
            throw WalletBackupFileError.incompleteWallet
        }
        let bytes = try JSONEncoder().encode(material)
        guard bytes.count <= WalletBackupFile.maxSize / 2 else { throw WalletBackupFileError.incompleteWallet }
        return bytes
    }

    static func preview(_ bytes: Data) throws -> MetaAccountModel {
        try decode(bytes).wallet
    }

    static func restoreOperation(
        _ bytes: Data, keystore: KeystoreProtocol = Keychain()
    ) throws -> PersistenceBoundImportOperation {
        let material = try decode(bytes)
        return PersistenceBoundImportOperation(keystore: keystore) { transaction in
            // Prove the entire backup in memory before the first persistent write.
            let expected = try material.verifiedCopy()
            let destination = material.walletWithFreshIdentifier()
            let allowed = ImportKeychainTransaction.secretTags(for: destination)
            for tag in allowed where try transaction.checkKey(for: tag) {
                throw WalletBackupFileError.incompleteWallet
            }
            for (slot, value) in material.slots {
                let tag = destination.metaId + slot
                guard allowed.contains(tag) else { throw WalletBackupFileError.invalidFile }
                try transaction.addKey(value, with: tag)
            }
            guard try readSlots(for: destination, in: transaction) == material.slots,
                  try prove(destination, using: transaction) == expected else {
                throw WalletBackupFileError.incompleteWallet
            }
            return destination
        }
    }

    private static func checkedWallet(
        in row: MetaAccountSelectionModel, matching expected: MetaAccountModel
    ) throws -> MetaAccountModel {
        guard row.identifier == expected.metaId, row.recordState == .supported,
              let wallet = row.wallet, let records = row.chainAccountRecords,
              Set(records.active) == wallet.chainAccounts, records.active.count == wallet.chainAccounts.count,
              WalletBackupMarkerStore.sameInventory(wallet, expected)
        else { throw WalletBackupFileError.incompleteWallet }
        guard records.alternatives.isEmpty, records.unusable.isEmpty else { throw PayloadError.storedAccounts }
        // The screen may still carry the pre-export backup marker. Capture current metadata
        // from the store and normalize its unordered relationship before comparing both reads.
        return wallet.replacingAssetsVisibility(wallet.assetsVisibility.sorted {
            ($0.assetId, $0.hidden ? 1 : 0) < ($1.assetId, $1.hidden ? 1 : 0)
        })
    }

    private static func readSlots(
        for wallet: MetaAccountModel,
        in keystore: KeystoreProtocol
    ) throws -> [String: Data] {
        var slots = [String: Data]()
        for tag in ImportKeychainTransaction.secretTags(for: wallet) {
            try Task.checkCancellation()
            do {
                slots[String(tag.dropFirst(wallet.metaId.count))] = try keystore.fetchKey(for: tag)
            } catch KeystoreError.noKeyFound {
                continue
            }
        }
        return slots
    }

    private static func decode(_ bytes: Data) throws -> Self {
        guard !bytes.isEmpty, bytes.count <= WalletBackupFile.maxSize / 2,
              let material = try? JSONDecoder().decode(Self.self, from: bytes) else {
            throw PayloadError.unsupported
        }
        try material.validateStructure()
        return material
    }

    private func validateStructure() throws {
        guard version == 1, !slots.isEmpty else { throw WalletBackupFileError.invalidFile }
        try Self.validateIdentities(wallet)
        let allowed = ImportKeychainTransaction.secretTags(for: wallet)
        guard slots.allSatisfy({ slot, bytes in
            allowed.contains(wallet.metaId + slot) && bytes.count <= 4096
        }) else { throw WalletBackupFileError.invalidFile }
    }

    private static func validateIdentities(_ wallet: MetaAccountModel) throws {
        guard !wallet.metaId.isEmpty, wallet.metaId.utf8.count <= 256,
              !wallet.name.isEmpty, wallet.name.utf8.count <= 4096,
              wallet.chainAccounts.count <= IOSPortableWalletSemanticMaterial.maxChains,
              (wallet.substratePublicKey == nil) == (wallet.substrateAccountId == nil),
              (wallet.ethereumPublicKey == nil) == (wallet.ethereumAddress == nil),
              wallet.substratePublicKey != nil || wallet.ethereumPublicKey != nil || wallet.legacyTonAccount != nil,
              wallet.legacyTonAccount == nil || (wallet.substratePublicKey == nil && wallet.ethereumPublicKey == nil)
        else { throw WalletBackupFileError.incompleteWallet }
        if let key = wallet.substratePublicKey {
            guard let crypto = CryptoType(rawValue: wallet.substrateCryptoType),
                  key.count == (crypto == .ecdsa ? 33 : 32), try key.publicKeyToAccountId() == wallet.substrateAccountId
            else { throw WalletBackupFileError.incompleteWallet }
        }
        if let key = wallet.ethereumPublicKey {
            guard [33, 64, 65].contains(key.count),
                  try key.ethereumAddressFromPublicKey() == wallet.ethereumAddress else {
                throw WalletBackupFileError.incompleteWallet
            }
        }
        var chains = Set<String>()
        for account in wallet.chainAccounts {
            guard !account.chainId.isEmpty,
                  account.chainId == account.chainId.trimmingCharacters(in: .whitespacesAndNewlines),
                  chains.insert(UniversalWalletChainAccountSupport.canonicalChainId(for: account.chainId)).inserted,
                  let crypto = CryptoType(rawValue: account.cryptoType),
                  account.publicKey.count == (crypto == .ecdsa ? 33 : 32) else {
                throw WalletBackupFileError.incompleteWallet
            }
            if let slot = UniversalWalletSlot(chainId: account.chainId) {
                guard !account.ethereumBased, slot.cryptoType == crypto, account.accountId == account.publicKey else {
                    throw WalletBackupFileError.incompleteWallet
                }
            } else {
                let id = account.ethereumBased
                    ? try account.publicKey.ethereumAddressFromPublicKey() : try account.publicKey
                    .publicKeyToAccountId()
                guard account.accountId == id, !account.ethereumBased || crypto == .ecdsa else {
                    throw WalletBackupFileError.incompleteWallet
                }
            }
        }
    }

    private func verifiedCopy() throws -> [String] {
        let memory = InMemoryKeychain()
        for (slot, value) in slots {
            try memory.addKey(value, with: wallet.metaId + slot)
        }
        return try Self.prove(wallet, using: memory)
    }

    private static func prove(_ wallet: MetaAccountModel, using keystore: KeystoreProtocol) throws -> [String] {
        let verifier = ProtectedWalletIdentityCheck()
        let proofs = verifier.fingerprint(of: wallet, keystore: keystore)
        guard ProtectedWalletIdentityCheck.provesEveryIdentity(proofs),
              Set(verifier.requiredEntries(for: wallet)).isSubset(of: Set(proofs)) else {
            throw WalletBackupFileError.incompleteWallet
        }
        for account in wallet.chainAccounts {
            if let slot = UniversalWalletSlot(chainId: account.chainId) {
                if slot.storedAccount(in: wallet) == account, proofs.contains("slot.\(slot.rawValue)=verified") {
                    continue
                }
                // Solana devnet and Nexus can have their own rows, while the generic
                // fingerprint checks the primary chain for each shared derivation slot.
                let canonical = ChainAccountModel(
                    chainId: slot.chainId,
                    accountId: account.accountId,
                    publicKey: account.publicKey,
                    cryptoType: account.cryptoType,
                    ethereumBased: account.ethereumBased
                )
                let proofWallet = wallet.replacingChainAccounts([canonical])
                let provider = KeychainUniversalWalletMnemonicProvider(keystore: keystore)
                guard slot.storedAccount(in: proofWallet) == canonical,
                      try provider.secret(for: proofWallet, slot: slot) != nil else {
                    throw WalletBackupFileError.incompleteWallet
                }
            } else if !proofs.contains("chain.\(account.chainId).\(account.accountId.toHex())=verified") {
                throw WalletBackupFileError.incompleteWallet
            }
        }
        return proofs
    }

    private func walletWithFreshIdentifier() -> MetaAccountModel {
        MetaAccountModel(
            metaId: UUID().uuidString, name: wallet.name, substrateAccountId: wallet.substrateAccountId,
            substrateCryptoType: wallet.substrateCryptoType, substratePublicKey: wallet.substratePublicKey,
            ethereumAddress: wallet.ethereumAddress, ethereumPublicKey: wallet.ethereumPublicKey,
            chainAccounts: wallet.chainAccounts, assetKeysOrder: wallet.assetKeysOrder,
            canExportEthereumMnemonic: wallet.canExportEthereumMnemonic, unusedChainIds: wallet.unusedChainIds,
            selectedCurrency: wallet.selectedCurrency, networkManagmentFilter: wallet.networkManagmentFilter,
            assetsVisibility: wallet.assetsVisibility, hasBackup: true, favouriteChainIds: wallet.favouriteChainIds,
            legacyTonAccount: wallet.legacyTonAccount,
            blockedIrohaChainIds: wallet.blockedIrohaChainIds
        )
    }
}
