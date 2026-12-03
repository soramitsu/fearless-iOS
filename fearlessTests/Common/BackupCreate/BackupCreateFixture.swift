import Foundation
import IrohaCrypto
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class BackupCreateFixture {
    static let password = "public-test-backup-password"
    let keychain = BackupCreateKeychain()
    let secrets = BackupCreateSecretProbe()
    let cloud = BackupCreateCloudProbe()
    let exporter = BackupCreateExportProbe()
    let repository = BackupCreateRepository()
    let manager = BackupCreateOperations()
    let output = BackupCreateOutput()
    let wallet: fearless.MetaAccountModel
    let substrate: ChainModel
    let ethereum: ChainModel
    let settings: SelectedWalletSettings
    private var subjects: [BackupCreatePasswordInteractor] = []
    private var temporaryFiles: [(URL, Data?)] = []

    init(crypto: CryptoType = .sr25519, mnemonic usePhrase: Bool = false, path: String = "//reviewed") throws {
        let derivation = MetaAccountOperationFactory(keystore: BackupCreateKeychain())
        let entropy = Data(repeating: 0, count: 16)
        let substratePublicKey: Data
        let ethereumPublicKey: Data
        if usePhrase {
            substratePublicKey = try derivation.publicKeyForExportEntropy(entropy, derivationPath: path, cryptoType: crypto, ethereumBased: false)
            ethereumPublicKey = try derivation.publicKeyForExportEntropy(entropy, derivationPath: "//44//60//0/0/7", cryptoType: .ecdsa, ethereumBased: true)
        } else {
            let isKeyFallback = crypto == .ed25519
            substratePublicKey = try derivation.publicKeyForExportSeed(
                Data(repeating: isKeyFallback ? 0x33 : 0x11, count: 32),
                derivationPath: isKeyFallback ? "" : path, cryptoType: crypto, ethereumBased: false
            )
            ethereumPublicKey = try derivation.publicKeyForExportSeed(Data(repeating: 0x22, count: 32), derivationPath: "", cryptoType: .ecdsa, ethereumBased: true)
        }
        wallet = fearless.MetaAccountModel(
            metaId: UUID().uuidString, name: "Reviewed wallet",
            substrateAccountId: substratePublicKey, substrateCryptoType: crypto.rawValue, substratePublicKey: substratePublicKey,
            ethereumAddress: try ethereumPublicKey.ethereumAddressFromPublicKey(), ethereumPublicKey: ethereumPublicKey,
            chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: true, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil, assetsVisibility: [],
            hasBackup: false, favouriteChainIds: []
        )
        substrate = Self.chain(ethereum: false)
        ethereum = Self.chain(ethereum: true)
        settings = SelectedWalletSettings(storageFacade: UserDataStorageTestFacade(), operationQueue: OperationQueue())
        settings.internalValue = wallet
        keychain.values[substrateSeedTag] = Data(repeating: 0x11, count: 32)
        keychain.values[ethereumSeedTag] = Data(repeating: 0x22, count: 32)
        keychain.values[entropyTag] = Data(repeating: 0, count: 16)
        keychain.values[substratePathTag] = Data(path.utf8)
        let ethereumPath = usePhrase ? "//44//60//0/0/7" : "m/44'/60'/0'/0/7"
        keychain.values[ethereumPathTag] = Data(ethereumPath.utf8)
        for item in try accounts() {
            let address = try AddressFactory.address(for: item.account.accountId, chain: item.chain)
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(address).json")
            temporaryFiles.append((url, try? Data(contentsOf: url)))
        }
    }

    var substrateSeedTag: String {
        fearless.KeystoreTagV2.substrateSeedTagForMetaId(wallet.metaId, accountId: nil)
    }

    var ethereumSeedTag: String {
        fearless.KeystoreTagV2.ethereumSecretKeyTagForMetaId(wallet.metaId, accountId: nil)
    }

    var substrateKeyTag: String {
        fearless.KeystoreTagV2.substrateSecretKeyTagForMetaId(wallet.metaId, accountId: nil)
    }

    var entropyTag: String {
        fearless.KeystoreTagV2.entropyTagForMetaId(wallet.metaId, accountId: nil)
    }

    var substratePathTag: String {
        fearless.KeystoreTagV2.substrateDerivationTagForMetaId(wallet.metaId, accountId: nil)
    }

    var ethereumPathTag: String {
        fearless.KeystoreTagV2.ethereumDerivationTagForMetaId(wallet.metaId, accountId: nil)
    }

    func accounts() throws -> [fearless.ChainAccountInfo] {
        try [account(), account(ethereum: true)]
    }

    func account(
        ethereum isEthereum: Bool = false, walletId: String? = nil,
        chainId: String? = nil, ethereumFlag: Bool? = nil
    ) throws -> fearless.ChainAccountInfo {
        let chain = isEthereum ? ethereum : substrate
        let accountId = try XCTUnwrap(isEthereum ? wallet.ethereumAddress : wallet.substrateAccountId)
        let publicKey = try XCTUnwrap(isEthereum ? wallet.ethereumPublicKey : wallet.substratePublicKey)
        let crypto = try XCTUnwrap(CryptoType(rawValue: wallet.substrateCryptoType))
        return fearless.ChainAccountInfo(chain: chain, account: fearless.ChainAccountResponse(
            chainId: chainId ?? chain.chainId, accountId: accountId, publicKey: publicKey,
            name: wallet.name, cryptoType: isEthereum ? .ecdsa : crypto, addressPrefix: chain.addressPrefix,
            isEthereumBased: ethereumFlag ?? isEthereum, isChainAccount: false,
            walletId: walletId ?? wallet.metaId
        ))
    }

    func make(
        _ option: ExportOption, accounts: [fearless.ChainAccountInfo]? = nil,
        options: [ExportOption]? = nil, flow: ExportFlow? = nil
    ) throws -> BackupCreatePasswordInteractor {
        let exportFlow = try flow ?? .multiple(wallet: wallet, accounts: accounts ?? self.accounts())
        let subject = BackupCreatePasswordInteractor(
            createPasswordFlow: .backupWallet(flow: exportFlow, options: options ?? [option]),
            accountOperationFactory: MetaAccountOperationFactory(keystore: keychain),
            accountRepository: AnyDataProviderRepository(repository), settings: settings,
            operationManager: manager, eventCenter: EventCenter(), secretManager: secrets,
            keystore: keychain, exportJsonWrapper: exporter
        )
        subject.cloudStorage = cloud
        subject.setup(with: output)
        subjects.append(subject)
        return subject
    }

    func start(
        _ option: ExportOption = .seed, accounts: [fearless.ChainAccountInfo]? = nil,
        options: [ExportOption]? = nil
    ) throws {
        try make(option, accounts: accounts, options: options).createAndBackupAccount(password: Self.password)
    }

    func cleanup() {
        cloud.close()
        manager.close()
        for (url, original) in temporaryFiles {
            guard let current = try? Data(contentsOf: url),
                  String(data: current, encoding: .utf8)?.hasPrefix("synthetic-") == true else { continue }
            if let original {
                try? original.write(to: url)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private static func chain(ethereum: Bool) -> ChainModel {
        ChainModel(
            rank: nil, disabled: false, chainId: ethereum ? "reviewed-ethereum" : "reviewed-substrate",
            paraId: nil, name: ethereum ? "Ethereum" : "Substrate", xcm: nil, nodes: [],
            addressPrefix: 42, icon: nil, options: ethereum ? [.ethereum] : nil,
            iosMinAppVersion: nil, identityChain: nil
        )
    }
}
