import IrohaCrypto
import SoraKeystore
import SSFCrypto

/// The words a Google Drive backup may use: only words that open both of the wallet's accounts.
enum BackupCreateMnemonicReader {
    static func request(
        wallet: MetaAccountModel, substrate: ChainAccountInfo,
        ethereum: ChainAccountInfo, keystore: KeystoreProtocol
    ) throws -> MetaAccountImportMnemonicRequest {
        let substrateAccountId = substrate.account.isChainAccount ? substrate.account.accountId : nil
        let ethereumAccountId = ethereum.account.isChainAccount ? ethereum.account.accountId : nil
        let entropyTag = KeystoreTagV2.entropyTagForMetaId(wallet.metaId, accountId: substrateAccountId)
        let entropy = try keystore.fetchKey(for: entropyTag)

        let mnemonic = try IRMnemonicCreator().mnemonic(fromEntropy: entropy)

        let substrateDerivationTag = KeystoreTagV2.substrateDerivationTagForMetaId(
            wallet.metaId, accountId: substrateAccountId
        )
        let ethereumDerivationTag = KeystoreTagV2.ethereumDerivationTagForMetaId(
            wallet.metaId, accountId: ethereumAccountId
        )

        let substrateDerivationPath: String = try keystore.fetchDeriviationForAddress(substrateDerivationTag) ?? ""
        guard let ethereumDerivationPath = try keystore.fetchDeriviationForAddress(ethereumDerivationTag) else {
            throw ConvenienceError(error: "Can't fetch derivation path for ethereum account")
        }

        // The phrase is the wallet's backup only if importing it recreates both of its accounts.
        let derivation = MetaAccountOperationFactory(keystore: keystore)
        // A wallet imported with an earlier browser extension's account restores it: the restore
        // picks the rule whose account the backup is filed under (SubstratePasswordRule).
        let substrateRestores = try derivation.entropyReproducesPublicKey(
            entropy,
            derivationPath: substrateDerivationPath,
            cryptoType: substrate.account.cryptoType,
            publicKey: substrate.account.publicKey
        )
        let ethereumAddress = try derivation.publicKeyForExportEntropy(
            entropy,
            derivationPath: ethereumDerivationPath,
            cryptoType: .ecdsa,
            ethereumBased: true
        ).ethereumAddressFromPublicKey()

        guard
            substrateRestores,
            ethereumAddress == ethereum.account.accountId
        else {
            throw BackupCreatePasswordError.unverifiedRecoveryPhrase
        }

        return MetaAccountImportMnemonicRequest(
            mnemonic: mnemonic,
            username: wallet.name,
            substrateDerivationPath: substrateDerivationPath,
            ethereumDerivationPath: ethereumDerivationPath,
            cryptoType: substrate.account.cryptoType,
            defaultChainId: nil
        )
    }
}
