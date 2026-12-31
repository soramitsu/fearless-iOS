import IrohaCrypto
import SoraFoundation
import SSFCloudStorage
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BackupRestoreFixture {
    let input = BackupRestoreInput()
    let router = BackupRestoreRouter()
    let logger = PoolManageLogger()
    let view = BackupRestoreView()
    let presenter: BackupPasswordPresenter
    let accounts: [BackupAccount]
    static let password = "synthetic-restore-password"
    static let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"

    init(accounts: [BackupAccount]? = nil, attach: Bool = true) throws {
        let selected = accounts ?? [BackupAccount(account: Self.seed(), current: true)]
        self.accounts = selected
        presenter = try BackupPasswordPresenter(
            backupAccounts: selected, interactor: input, router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")), logger: logger
        )
        if attach {
            presenter.didLoad(view: view)
        }
    }

    func password(_ value: String? = nil) throws {
        let handler = try XCTUnwrap(view.model).inputHandler
        XCTAssertTrue(handler.didReceiveReplacement(value ?? Self.password, for: NSRange(location: 0, length: (handler.value as NSString).length)))
    }

    func receive(_ account: OpenBackupAccount) throws {
        try password()
        presenter.didContinueButtonTapped()
        presenter.didReceiveBackup(result: .success(account))
    }

    static func seed() -> OpenBackupAccount {
        OpenBackupAccount(
            name: "Synthetic backup", address: "synthetic-backup-address", cryptoType: "SR25519",
            substrateDerivationPath: "//synthetic-substrate", ethDerivationPath: "m/44'/60'/0'/0/7",
            backupAccountType: [.seed],
            encryptedSeed: OpenBackupAccount.Seed(substrateSeed: "0x" + String(repeating: "01", count: 32), ethSeed: "0x" + String(repeating: "02", count: 32))
        )
    }

    static func mnemonic() -> OpenBackupAccount {
        OpenBackupAccount(
            name: "Synthetic backup", address: "synthetic-backup-address", passphrase: phrase, cryptoType: "SR25519",
            substrateDerivationPath: "//synthetic-substrate", ethDerivationPath: "m/44'/60'/0'/0/7",
            backupAccountType: [.passphrase]
        )
    }

    static func json(ethereum: Bool = true) -> OpenBackupAccount {
        OpenBackupAccount(
            name: "Synthetic backup", address: "synthetic-backup-address", cryptoType: "SR25519", backupAccountType: [.json],
            json: OpenBackupAccount.Json(substrateJson: "synthetic-substrate-json", ethJson: ethereum ? "synthetic-ethereum-json" : nil)
        )
    }
}

final class BackupRestoreInput: BackupPasswordInteractorInput {
    weak var output: BackupPasswordInteractorOutput?
    var setups = 0
    var signIns = 0
    var backups: [(account: OpenBackupAccount, password: String)] = []
    var requests: [MetaAccountImportRequest] = []
    var phrases: [String] = []
    var rejectMnemonic = false
    func setup(with output: BackupPasswordInteractorOutput) {
        self.output = output; setups += 1
    }

    func setup() {
        XCTFail("Backup restore must use its typed output setup")
    }

    func importBackup(account: OpenBackupAccount, password: String) {
        backups.append((account, password))
    }

    func signInIfNeeded() {
        signIns += 1
    }

    func importMetaAccount(request: MetaAccountImportRequest) {
        requests.append(request)
    }

    func importUniqueChain(request _: UniqueChainImportRequest) {
        XCTFail("Backup restore must import the reviewed wallet")
    }

    func deriveMetadataFromKeystore(_: String) {
        XCTFail("Unexpected unreviewed metadata operation")
    }

    func createMnemonicFromString(_ phrase: String) -> IRMnemonicProtocol? {
        phrases.append(phrase)
        return rejectMnemonic ? nil : try? IRMnemonicCreator().mnemonic(fromList: phrase)
    }
}

final class BackupRestoreView: UIViewController, BackupPasswordViewInput {
    var names: [String] = []
    var model: InputViewModelProtocol?
    var starts = 0
    var stops = 0
    func didReceive(walletName: String) {
        names.append(walletName)
    }

    func setPasswordInputViewModel(_ viewModel: InputViewModelProtocol) {
        model = viewModel
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
    }
}

final class BackupRestoreRouter: BackupPasswordRouterInput {
    var dismissed = 0
    var imported: [[BackupAccount]] = []
    var errors: [Error] = []
    var alerts: [(title: String, message: String?, actions: [SheetAlertPresentableAction])] = []
    func dismiss(view _: ControllerBackedProtocol?) {
        dismissed += 1
    }

    func showWalletImportedScreen(backupAccounts: [BackupAccount], from _: ControllerBackedProtocol?) {
        imported.append(backupAccounts)
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error)
        return true
    }

    func present(message: String?, title: String, closeAction _: String?, from _: ControllerBackedProtocol?, actions: [SheetAlertPresentableAction]) {
        alerts.append((title, message, actions))
    }
}

final class BackupRestoreScreenOutput: BackupPasswordViewOutput {
    var loads = 0
    var backs = 0
    var continues = 0
    func didLoad(view _: BackupPasswordViewInput) {
        loads += 1
    }

    func didBackButtonTapped() {
        backs += 1
    }

    func didContinueButtonTapped() {
        continues += 1
    }
}
