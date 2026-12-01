import IrohaCrypto
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class ExportMaterialOutput: ExportSeedInteractorOutputProtocol, ExportMnemonicInteractorOutputProtocol {
    func didReceive(exportData: [ExportSeedData], notShown _: [ExportSeedNotShown]) {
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

final class ExportMaterialFixture {
    let backup: BackupCreateFixture
    let output = ExportMaterialOutput()
    let events = ExportMaterialEvents()
    let seed: ExportSeedInteractor
    let mnemonic: ExportMnemonicInteractor

    init(crypto: CryptoType = .sr25519) throws {
        backup = try BackupCreateFixture(crypto: crypto)
        seed = ExportSeedInteractor(
            keystore: backup.keychain, accountRepository: AnyDataProviderRepository(backup.repository),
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

    func alternateAccount() -> ChainAccountModel {
        ChainAccountModel(
            chainId: "other-reviewed-chain", accountId: Data(repeating: 0x55, count: 32),
            publicKey: Data(repeating: 0x55, count: 32), cryptoType: CryptoType.sr25519.rawValue,
            ethereumBased: false
        )
    }

    func cleanup() {
        events.onEvent = nil
        backup.cleanup()
    }
}
