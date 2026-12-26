import SSFCloudStorage
import SSFModels

enum BackupCreateMaterialFactory {
    static func makeAccount(
        wallet: MetaAccountModel, requestType: BackupCreatePasswordFlow.RequestType
    ) throws -> OpenBackupAccount {
        switch requestType {
        case let .mnemonic(request):
            return mnemonicAccount(wallet: wallet, request: request)
        case let .jsons(jsons):
            return try jsonAccount(wallet: wallet, jsons: jsons)
        case let .seeds(seeds):
            return try seedAccount(wallet: wallet, seeds: seeds)
        }
    }

    private static func seedAccount(
        wallet: MetaAccountModel,
        seeds: [ExportSeedData]
    ) throws -> OpenBackupAccount {
        guard !seeds.isEmpty else {
            throw BackupCreatePasswordError.incompleteBackupMaterial
        }
        let substrateRestoreSeed = seeds.first(where: { !$0.chain.isEthereumBased })
        let ethereumRestoreSeed = seeds.first(where: { $0.chain.isEthereumBased })

        let substrateSeed = substrateRestoreSeed?.seed.toHex(includePrefix: true)
        let ethSeed = ethereumRestoreSeed?.seed.toHex(includePrefix: true)
        let seed = OpenBackupAccount.Seed(
            substrateSeed: substrateSeed,
            ethSeed: ethSeed
        )
        let cryptoType = CryptoType(rawValue: wallet.substrateCryptoType)

        // The Ethereum seed is the private key itself and needs no path, but iOS releases before
        // 4.2 import it only when the backup also carries one. An empty path keeps the key as it
        // is; Android ignores the path for a seed.
        return OpenBackupAccount(
            name: wallet.name,
            address: wallet.backupAddress,
            cryptoType: cryptoType?.stringValue.uppercased(),
            substrateDerivationPath: substrateRestoreSeed?.derivationPath,
            ethDerivationPath: ethereumRestoreSeed.map { $0.derivationPath ?? "" },
            backupAccountType: [.seed],
            encryptedSeed: seed
        )
    }

    private static func jsonAccount(
        wallet: MetaAccountModel,
        jsons: [RestoreJson]
    ) throws -> OpenBackupAccount {
        guard !jsons.isEmpty else {
            throw BackupCreatePasswordError.incompleteBackupMaterial
        }
        let substrateRestoreJson = jsons.first(where: { !$0.chain.isEthereumBased })
        let ethereumRestoreJson = jsons.first(where: { $0.chain.isEthereumBased })

        let json = OpenBackupAccount.Json(
            substrateJson: substrateRestoreJson?.data,
            ethJson: ethereumRestoreJson?.data
        )
        let cryptoType = CryptoType(rawValue: wallet.substrateCryptoType)

        return OpenBackupAccount(
            name: wallet.name,
            address: wallet.backupAddress,
            cryptoType: cryptoType?.stringValue.uppercased(),
            backupAccountType: [.json],
            json: json
        )
    }

    private static func mnemonicAccount(
        wallet: MetaAccountModel,
        request: MetaAccountImportMnemonicRequest
    ) -> OpenBackupAccount {
        OpenBackupAccount(
            name: request.username,
            address: wallet.backupAddress,
            passphrase: request.mnemonic.toString(),
            cryptoType: request.cryptoType.stringValue.uppercased(),
            substrateDerivationPath: request.substrateDerivationPath,
            ethDerivationPath: request.ethereumDerivationPath,
            backupAccountType: [.passphrase]
        )
    }

    static func matchesReadback(_ actual: OpenBackupAccount, expected: OpenBackupAccount) -> Bool {
        actual.address == expected.address &&
            actual.name == expected.name &&
            actual.cryptoType == expected.cryptoType &&
            actual.substrateDerivationPath == expected.substrateDerivationPath &&
            actual.ethDerivationPath == expected.ethDerivationPath &&
            actual.backupAccountType == expected.backupAccountType &&
            actual.passphrase == expected.passphrase &&
            actual.json?.substrateJson == expected.json?.substrateJson &&
            actual.json?.ethJson == expected.json?.ethJson &&
            actual.encryptedSeed?.substrateSeed == expected.encryptedSeed?.substrateSeed &&
            actual.encryptedSeed?.ethSeed == expected.encryptedSeed?.ethSeed
    }
}
