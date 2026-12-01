import IrohaCrypto
import SoraKeystore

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
