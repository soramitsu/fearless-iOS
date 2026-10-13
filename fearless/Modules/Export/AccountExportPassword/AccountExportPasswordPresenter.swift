import Foundation
import SoraFoundation

final class AccountExportPasswordPresenter {
    weak var view: AccountExportPasswordViewProtocol?
    var wireframe: AccountExportPasswordWireframeProtocol!
    var interactor: AccountExportPasswordInteractorInputProtocol!

    private let passwordInputViewModel = {
        InputViewModel(inputHandler: InputHandler(predicate: NSPredicate.notEmpty))
    }()

    private let confirmationViewModel = {
        InputViewModel(inputHandler: InputHandler(predicate: NSPredicate.notEmpty))
    }()

    let localizationManager: LocalizationManagerProtocol

    let flow: ExportFlow

    init(flow: ExportFlow, localizationManager: LocalizationManagerProtocol) {
        self.flow = flow
        self.localizationManager = localizationManager
    }
}

extension AccountExportPasswordPresenter: AccountExportPasswordPresenterProtocol {
    func setup() {
        view?.setPasswordInputViewModel(passwordInputViewModel)
        view?.setPasswordConfirmationViewModel(confirmationViewModel)

        let locale = localizationManager.selectedLocale

        let title = R.string.localizable.accountExportWarningTitle(preferredLanguages: locale.rLanguages)
        let message = R.string.localizable.accountExportWarningMessage(preferredLanguages: locale.rLanguages)

        let cancelTitle = R.string.localizable.commonCancel(preferredLanguages: locale.rLanguages)
        let cancelAction = SheetAlertPresentableAction(title: cancelTitle) { [weak self] in
            self?.wireframe.back(from: self?.view)
        }

        let proceedTitle = R.string.localizable.commonProceed(preferredLanguages: locale.rLanguages)
        let proceedAction = SheetAlertPresentableAction(title: proceedTitle, style: .pinkBackgroundWhiteText)
        let viewModel = SheetAlertPresentableViewModel(
            title: title,
            message: message,
            actions: [proceedAction, cancelAction],
            closeAction: nil,
            icon: R.image.iconWarningBig()
        )

        wireframe.present(viewModel: viewModel, from: view)
    }

    func proceed() {
        let password = passwordInputViewModel.inputHandler.normalizedValue

        guard password == confirmationViewModel.inputHandler.normalizedValue else {
            view?.set(error: .passwordMismatch)
            return
        }

        switch flow {
        case let .single(chain, address, wallet):
            interactor.exportAccount(
                address: address,
                password: password,
                chain: chain,
                wallet: wallet
            )
        case let .multiple(wallet, _):
            interactor.exportWallet(
                wallet: wallet,
                accounts: flow.exportingAccounts,
                password: password
            )
        }
    }
}

extension AccountExportPasswordPresenter: AccountExportPasswordInteractorOutputProtocol {
    func didExport(jsons: [RestoreJson]) {
        wireframe.showJSONExport(jsons, flow: flow, from: view)
    }

    func didReceive(error: Error) {
        if let batch = error as? AccountExportBatchError {
            presentIncompleteExport(batch)
            return
        }
        if !wireframe.present(error: error, from: view, locale: localizationManager.selectedLocale) {
            _ = wireframe.present(
                error: CommonError.undefined,
                from: view,
                locale: localizationManager.selectedLocale
            )
        }
    }
}

private extension AccountExportPasswordPresenter {
    func presentIncompleteExport(_ error: AccountExportBatchError) {
        let locale = localizationManager.selectedLocale
        let path = Bundle.main.path(forResource: localizationManager.selectedLocalization, ofType: "lproj")
            ?? Bundle.main.path(forResource: "en", ofType: "lproj")
        let bundle = path.flatMap(Bundle.init(path:)) ?? .main
        func text(_ key: String) -> String {
            bundle.localizedString(forKey: "export.json.partial." + key, value: nil, table: "Localizable")
        }
        let accounts = error.unavailable.map { info in
            let address = try? AddressFactory.address(for: info.account.accountId, chain: info.chain)
            return info.chain.name + (address.map { " · " + $0 } ?? "")
        }.joined(separator: "\n")
        let actions: [SheetAlertPresentableAction] = error.available.isEmpty ? [] : [
            SheetAlertPresentableAction(title: text("action"), style: .pinkBackgroundWhiteText) { [weak self] in
                guard let self else { return }
                self.wireframe.showJSONExport(error.available, flow: self.flow, from: self.view)
            }
        ]
        let viewModel = SheetAlertPresentableViewModel(
            title: text("title"),
            message: String(format: text("message"), locale: locale, accounts),
            actions: actions,
            closeAction: R.string.localizable.commonClose(preferredLanguages: locale.rLanguages),
            icon: R.image.iconWarningBig()
        )
        wireframe.present(viewModel: viewModel, from: view)
    }
}
