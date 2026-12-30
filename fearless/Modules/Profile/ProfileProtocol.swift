import Foundation
import SSFModels

protocol ProfileViewProtocol: ControllerBackedProtocol {
    func didReceive(state: ProfileViewState)
}

protocol ProfilePresenterProtocol: AnyObject {
    func didLoad(view: ProfileViewProtocol)
    func activateAccountDetails()
    func activateOption(_ option: ProfileOption)
    func logout()
    func switcherValueChanged(isOn: Bool, index: Int)
}

protocol ProfileInteractorInputProtocol: AnyObject {
    func setup(with output: ProfileInteractorOutputProtocol)
    func updateWallet(_ wallet: MetaAccountModel)
    func logout(completion: @escaping () -> Void)
    func update(currency: Currency)
}

protocol ProfileInteractorOutputProtocol: AnyObject {
    func didReceive(wallet: MetaAccountModel)
    func didReceiveUserDataProvider(error: Error)
    func didRecieve(selectedCurrency: Currency)
    func didReceiveWalletBalances(_ balances: Result<[MetaAccountId: WalletBalanceInfo], Error>)
    func didReceiveMissingAccount(issues: [ChainIssue])
}

protocol ProfileWireframeProtocol: ErrorPresentable,
    SheetAlertPresentable,
    WebPresentable,
    ModalAlertPresenting,
    AddressOptionsPresentable,
    AccountManagementPresentable {
    func showAccountDetails(
        from view: ProfileViewProtocol?,
        metaAccount: MetaAccountModel
    )
    func showAccountSelection(
        from view: ProfileViewProtocol?,
        moduleOutput: WalletsManagmentModuleOutput
    )
    func showLanguageSelection(from view: ProfileViewProtocol?)
    func showPincodeChange(from view: ProfileViewProtocol?)
    func authorizeBiometryEnabling(from view: ProfileViewProtocol?, completion: @escaping (Bool) -> Void)
    func showAbout(from view: ProfileViewProtocol?)
    func logout(from view: ProfileViewProtocol?)
    func showCheckPincode(
        from view: ProfileViewProtocol?,
        output: CheckPincodeModuleOutput
    )
    func showSelectCurrency(from view: ProfileViewProtocol?, with: MetaAccountModel)
    func close(view: ControllerBackedProtocol?)
    func showPolkaswapDisclaimer(from view: ControllerBackedProtocol?)
    func showWalletConnect(from view: ControllerBackedProtocol?)
    func showNetworkAssets(from view: ControllerBackedProtocol?, wallet: MetaAccountModel)
    func showTonConnect(from view: ControllerBackedProtocol?)
    /// The PIN or biometrics before the wallet's stored phrase is read to add accounts.
    func authorizeAddingAccounts(from view: ProfileViewProtocol?, completion: @escaping (Bool) -> Void)
    func showWalletPhraseImport(from view: ControllerBackedProtocol?, wallet: MetaAccountModel)
    func showIrohaConnect(from view: ControllerBackedProtocol?)
    func showPreviousData(from view: ControllerBackedProtocol?)
    func showEmergencyMaterial(from view: ControllerBackedProtocol?)
}

protocol ProfileViewFactoryProtocol: AnyObject {
    static func createView() -> ProfileViewProtocol?
}

extension ProfileWireframeProtocol {
    func showPreviousData(from view: ControllerBackedProtocol?) {
        RetainedDataRestoreRouter.shared.showPreviousData(from: view)
    }

    func showEmergencyMaterial(from view: ControllerBackedProtocol?) {
        RetainedDataRestoreRouter.shared.showEmergencyMaterial(from: view)
    }

    func showNetworkAssets(from _: ControllerBackedProtocol?, wallet _: MetaAccountModel) {}
    func showTonConnect(from _: ControllerBackedProtocol?) {}
    func authorizeAddingAccounts(from _: ProfileViewProtocol?, completion: @escaping (Bool) -> Void) {
        completion(false)
    }

    func showWalletPhraseImport(from _: ControllerBackedProtocol?, wallet _: MetaAccountModel) {}
    func showIrohaConnect(from _: ControllerBackedProtocol?) {}
}
