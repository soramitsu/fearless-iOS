import IrohaCrypto
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class ExportMaterialOutput: ExportSeedInteractorOutputProtocol, ExportMnemonicInteractorOutputProtocol {
    var missingSeeds: [ExportSeedNotShown] = []
    var missingMnemonics: [ExportMnemonicNotShown] = []

    func didReceive(exportDatas: [ExportMnemonicData], notShown: [ExportMnemonicNotShown]) {
        missingMnemonics = notShown
        if exportDatas.isEmpty, let error = notShown.first?.error {
            didReceive(error: error)
        } else {
            didReceive(exportDatas: exportDatas)
        }
    }

    func didReceive(exportData: [ExportSeedData], notShown: [ExportSeedNotShown]) {
        missingSeeds = notShown
        didReceive(exportData: exportData)
    }

    let terminal = XCTestExpectation(description: "Export terminal result")
    var seeds: [[ExportSeedData]] = []
    var mnemonics: [[ExportMnemonicData]] = []
    var errors: [Error] = []
    var mainThreadFlags: [Bool] = []

    func didReceive(exportData: [ExportSeedData]) {
        seeds.append(exportData)
        finish()
    }

    func didReceive(exportDatas: [ExportMnemonicData]) {
        mnemonics.append(exportDatas)
        finish()
    }

    func didReceive(error: Error) {
        errors.append(error)
        finish()
    }

    private func finish() {
        mainThreadFlags.append(Thread.isMainThread)
        terminal.fulfill()
    }
}

final class ExportMaterialEvents: EventCenterProtocol {
    private let lock = NSLock()
    private var recorded: [MetaAccountModelChangedEvent] = []
    var onEvent: (() -> Void)?
    var events: [MetaAccountModelChangedEvent] {
        lock.withLock { recorded }
    }

    func notify(with event: EventProtocol) {
        guard let event = event as? MetaAccountModelChangedEvent else { return }
        lock.withLock { recorded.append(event) }
        onEvent?()
    }

    func add(observer _: EventVisitorProtocol, dispatchIn _: DispatchQueue?) {}
    func remove(observer _: EventVisitorProtocol) {}
}

final class ExportMaterialMarker: WalletBackupMarkerWriting {
    var saved: [fearless.MetaAccountModel] = []
    var failure: Error?

    func recordBackup(of wallet: fearless.MetaAccountModel, completion: @escaping (Result<fearless.MetaAccountModel, Error>) -> Void) {
        if let failure {
            completion(.failure(failure))
        } else {
            let marked = wallet.replacingIsBackuped(true)
            saved.append(marked)
            completion(.success(marked))
        }
    }
}

final class ExportMaterialFixture {
    let marker = ExportMaterialMarker()
    let backup: BackupCreateFixture
    let output = ExportMaterialOutput()
    let events = ExportMaterialEvents()
    let seed: ExportSeedInteractor
    let mnemonic: ExportMnemonicInteractor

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
        let wallet = fearless.MetaAccountModel(
            metaId: UUID().uuidString, name: "Reviewed wallet",
            substrateAccountId: substratePublicKey, substrateCryptoType: crypto.rawValue, substratePublicKey: substratePublicKey,
            ethereumAddress: try ethereumPublicKey.ethereumAddressFromPublicKey(), ethereumPublicKey: ethereumPublicKey,
            chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: true, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil, assetsVisibility: [],
            hasBackup: false, favouriteChainIds: []
        )
        backup = try BackupCreateFixture(crypto: crypto, wallet: wallet)
        if usePhrase { backup.keychain.values[backup.ethereumPathTag] = Data("//44//60//0/0/7".utf8) }
        seed = ExportSeedInteractor(
            seedReader: VerifiedSeedExportReader(keystore: backup.keychain), backupMarker: marker,
            operationManager: backup.manager,
            chainRepository: AnyDataProviderRepository(AlchemyNftRepository(chains: [])), eventCenter: events
        )
        mnemonic = ExportMnemonicInteractor(
            keystore: backup.keychain, repository: AnyDataProviderRepository(backup.repository),
            operationManager: backup.manager
        )
        seed.presenter = output
        mnemonic.presenter = output
    }

    func alternateAccount(mnemonic: Bool = false) throws -> ChainAccountModel {
        let derivation = MetaAccountOperationFactory(keystore: backup.keychain)
        let key = try mnemonic
            ? derivation.publicKeyForExportEntropy(Data(repeating: 0, count: 16), derivationPath: "", cryptoType: .sr25519, ethereumBased: false)
            : derivation.publicKeyForExportSeed(Data(repeating: 0x77, count: 32), derivationPath: "", cryptoType: .sr25519, ethereumBased: false)
        return ChainAccountModel(
            chainId: mnemonic ? backup.substrate.chainId : "other-reviewed-chain", accountId: key, publicKey: key,
            cryptoType: CryptoType.sr25519.rawValue, ethereumBased: false
        )
    }

    func cleanup() {
        events.onEvent = nil
        backup.cleanup()
    }
}
