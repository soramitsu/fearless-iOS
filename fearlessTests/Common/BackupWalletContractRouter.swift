import Foundation
import SSFModels
@testable import fearless

final class BackupWalletContractRouter: BackupWalletRouterInput {
    struct PasswordRoute {
        let wallet: MetaAccountModel
        let accounts: [ChainAccountInfo]
        let options: [ExportOption]
        let output: BackupCreatePasswordModuleOutput?
    }

    var exports: [(kind: String, flow: ExportFlow)] = []
    var passwords: [PasswordRoute] = []
    var details: [MetaAccountModel] = []
    var dismissals = 0
    var sheets: [SheetAlertPresentableViewModel] = []
    var errors: [Error] = []
    var successes: [String] = []
    func showMnemonicExport(flow: ExportFlow, from _: ControllerBackedProtocol?) {
        exports.append(("mnemonic", flow))
    }

    func showKeystoreExport(flow: ExportFlow, from _: ControllerBackedProtocol?) {
        exports.append(("keystore", flow))
    }

    func showSeedExport(flow: ExportFlow, from _: ControllerBackedProtocol?) {
        exports.append(("seed", flow))
    }

    func showCreatePassword(
        wallet: MetaAccountModel, accounts: [ChainAccountInfo], options: [ExportOption],
        from _: ControllerBackedProtocol?, moduleOutput: BackupCreatePasswordModuleOutput?
    ) {
        passwords.append(PasswordRoute(wallet: wallet, accounts: accounts, options: options, output: moduleOutput))
    }

    func showWalletDetails(wallet: MetaAccountModel, from _: ControllerBackedProtocol?) { details.append(wallet) }
    func dismiss(view _: ControllerBackedProtocol?) { dismissals += 1 }
    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        sheets.append(viewModel)
    }

    func present(
        message: String?, title: String, closeAction: String?, from _: ControllerBackedProtocol?,
        actions: [SheetAlertPresentableAction]
    ) {
        sheets.append(SheetAlertPresentableViewModel(
            title: title, message: message, actions: actions, closeAction: closeAction
        ))
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error)
        return true
    }

    func presentSuccessNotification(
        _ title: String, from _: ControllerBackedProtocol?, completion closure: (() -> Void)?
    ) {
        successes.append(title)
        closure?()
    }
}
