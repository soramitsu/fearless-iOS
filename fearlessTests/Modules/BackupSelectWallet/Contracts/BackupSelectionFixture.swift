import SoraFoundation
import SSFCloudStorage
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BackupSelectionFixture {
    let input = BackupSelectionInput()
    let router = BackupSelectionRouter()
    let view = BackupSelectionView()
    let presenter: BackupSelectWalletPresenter
    init(accounts: [OpenBackupAccount]?) throws {
        presenter = try BackupSelectWalletPresenter(
            accounts: accounts,
            interactor: input,
            router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        presenter.didLoad(view: view)
    }

    static func accounts() -> [OpenBackupAccount] {
        [OpenBackupAccount(name: "First wallet", address: "synthetic-first"),
         OpenBackupAccount(address: "synthetic-unnamed"),
         OpenBackupAccount(name: "Last wallet", address: "synthetic-last")]
    }
}

final class BackupSelectionInput: BackupSelectWalletInteractorInput {
    weak var output: BackupSelectWalletInteractorOutput?
    var setups = 0
    var fetches = 0
    var disconnects = 0
    func setup(with output: BackupSelectWalletInteractorOutput) {
        self.output = output; setups += 1
    }

    func fetchBackupAccounts() {
        fetches += 1
    }

    func disconnect() {
        disconnects += 1
    }
}

final class BackupSelectionView: UIViewController, BackupSelectWalletViewInput {
    var names: [[String]] = []
    var starts = 0
    var stops = 0
    func didReceive(viewModels: [String]) {
        names.append(viewModels)
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
    }
}

final class BackupSelectionRouter: BackupSelectWalletRouterInput {
    var selections: [[BackupAccount]] = []
    var dismissals = 0
    var creates = 0
    var alerts: [(title: String, actions: [SheetAlertPresentableAction])] = []
    func presentBackupPasswordScreen(for backupAccounts: [BackupAccount], from _: ControllerBackedProtocol?) {
        selections.append(backupAccounts)
    }

    func showWalletNameScreen(from _: ControllerBackedProtocol?) {
        creates += 1
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }

    func present(message _: String?, title: String, closeAction _: String?, from _: ControllerBackedProtocol?, actions: [SheetAlertPresentableAction]) {
        alerts.append((title, actions))
    }
}

final class BackupSelectionScreenOutput: BackupSelectWalletViewOutput {
    var loads = 0
    var selections: [IndexPath] = []
    var backs = 0
    var creates = 0
    var appearances = 0
    var dismissals = 0
    func didLoad(view _: BackupSelectWalletViewInput) {
        loads += 1
    }

    func didTap(on indexPath: IndexPath) {
        selections.append(indexPath)
    }

    func didBackButtonTapped() {
        backs += 1
    }

    func didCreateNewAccountButtonTapped() {
        creates += 1
    }

    func viewDidAppear() {
        appearances += 1
    }

    func beingDismissed() {
        dismissals += 1
    }
}
