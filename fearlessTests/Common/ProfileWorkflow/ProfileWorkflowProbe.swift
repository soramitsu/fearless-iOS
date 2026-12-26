import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class ProfileWorkflowInteractor: ProfileInteractorInputProtocol {
    weak var output: ProfileInteractorOutputProtocol?
    var setupCount = 0
    var currencies: [Currency] = []
    var updatedWallets: [MetaAccountModel] = []
    var logoutCompletions: [() -> Void] = []
    func setup(with output: ProfileInteractorOutputProtocol) {
        self.output = output; setupCount += 1
    }

    func updateWallet(_ wallet: MetaAccountModel) {
        updatedWallets.append(wallet)
    }

    func update(currency: Currency) {
        currencies.append(currency)
    }

    func logout(completion: @escaping () -> Void) {
        logoutCompletions.append(completion)
    }
}

final class ProfileWorkflowView: ProfileViewProtocol {
    let controller = UIViewController()
    var isSetup = true
    var models: [ProfileViewModelProtocol] = []
    func didReceive(state: ProfileViewState) {
        if case let .loaded(model) = state {
            models.append(model)
        }
    }
}

final class ProfileWorkflowWireframe: ProfileWireframeProtocol {
    var biometricAuthorization = true

    func authorizeBiometryEnabling(from _: ProfileViewProtocol?, completion: @escaping (Bool) -> Void) {
        completion(biometricAuthorization)
    }

    var events: [String] = []
    var wallets: [MetaAccountModel] = []
    var accountAuthorization = true
    var onAccountAuthorization: (() -> Void)?
    var phraseImportWallets: [MetaAccountModel] = []
    var sheets: [SheetAlertPresentableViewModel] = []
    var errors: [Error] = []
    var errorHandled = true
    weak var pincodeOutput: CheckPincodeModuleOutput?
    weak var walletOutput: WalletsManagmentModuleOutput?
    var importSources: [AccountImportSource] = []

    func showAccountDetails(from _: ProfileViewProtocol?, metaAccount: MetaAccountModel) {
        events.append("details"); wallets.append(metaAccount)
    }

    func showAccountSelection(from _: ProfileViewProtocol?, moduleOutput: WalletsManagmentModuleOutput) {
        events.append("wallets"); walletOutput = moduleOutput
    }

    func showLanguageSelection(from _: ProfileViewProtocol?) {
        events.append("language")
    }

    func showPincodeChange(from _: ProfileViewProtocol?) {
        events.append("pincode")
    }

    func showAbout(from _: ProfileViewProtocol?) {
        events.append("about")
    }

    func logout(from _: ProfileViewProtocol?) {
        events.append("logout")
    }

    func showCheckPincode(from _: ProfileViewProtocol?, output: CheckPincodeModuleOutput) {
        events.append("checkPincode"); pincodeOutput = output
    }

    func showSelectCurrency(from _: ProfileViewProtocol?, with wallet: MetaAccountModel) {
        events.append("currency"); wallets.append(wallet)
    }

    func close(view _: ControllerBackedProtocol?) {
        events.append("close")
    }

    func showPolkaswapDisclaimer(from _: ControllerBackedProtocol?) {
        events.append("disclaimer")
    }

    func showWalletConnect(from _: ControllerBackedProtocol?) {
        events.append("walletConnect")
    }

    func showNetworkAssets(from _: ControllerBackedProtocol?, wallet: MetaAccountModel) {
        events.append("assets"); wallets.append(wallet)
    }

    func showTonConnect(from _: ControllerBackedProtocol?) {
        events.append("ton")
    }

    func authorizeAddingAccounts(from _: ProfileViewProtocol?, completion: @escaping (Bool) -> Void) {
        events.append("authorizeAccounts")
        onAccountAuthorization?()
        completion(accountAuthorization)
    }

    func showWalletPhraseImport(from _: ControllerBackedProtocol?, wallet: MetaAccountModel) {
        events.append("phraseImport"); phraseImportWallets.append(wallet)
    }

    func showPreviousData(from _: ControllerBackedProtocol?) {
        events.append("previousData")
    }

    func showEmergencyMaterial(from _: ControllerBackedProtocol?) {
        events.append("emergencyMaterial")
    }

    func showIrohaConnect(from _: ControllerBackedProtocol?) {
        events.append("iroha")
    }

    func showCreateNewWallet(from _: ControllerBackedProtocol?) {
        events.append("create")
    }

    func showImportWallet(defaultSource: AccountImportSource, from _: ControllerBackedProtocol?) {
        events.append("import"); importSources.append(defaultSource)
    }

    func showBackupSelectWallet(from _: ControllerBackedProtocol?) {
        events.append("backup")
    }

    func showGetPreinstalledWallet(from _: ControllerBackedProtocol?) {
        events.append("preinstalled")
    }

    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        sheets.append(viewModel)
    }

    func present(message _: String?, title _: String, closeAction _: String?, from _: ControllerBackedProtocol?, actions _: [SheetAlertPresentableAction]) {
        XCTFail("Unexpected generic alert")
    }

    func presentInfo(message _: String?, title _: String, from _: ControllerBackedProtocol?) {
        XCTFail("Unexpected info alert")
    }

    func showWeb(url _: URL, from _: ControllerBackedProtocol, style _: WebPresentableStyle) {
        XCTFail("Unexpected web navigation")
    }

    func presentSuccessNotification(_: String, from _: ControllerBackedProtocol?, completion _: (() -> Void)?) {
        XCTFail("Unexpected notification")
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error); return errorHandled
    }
}

final class ProfileWorkflowEnroller: UniversalWalletAccountEnrolling {
    var wallets: [MetaAccountModel] = []
    var completions: [(Result<MetaAccountModel, Error>) -> Void] = []

    func addMissingAccounts(
        to wallet: MetaAccountModel,
        completion: @escaping (Result<MetaAccountModel, Error>) -> Void
    ) {
        wallets.append(wallet); completions.append(completion)
    }
}

@MainActor
final class ProfileWorkflowFixture {
    let display = ProfileDisplayFixture()
    let interactor = ProfileWorkflowInteractor()
    let wireframe = ProfileWorkflowWireframe()
    let enroller = ProfileWorkflowEnroller()
    let view = ProfileWorkflowView()
    let center = EventCenter()
    let localization: LocalizationManager
    let presenter: ProfilePresenter

    init() throws {
        localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        presenter = ProfilePresenter(
            viewModelFactory: display.factory,
            interactor: interactor,
            wireframe: wireframe,
            logger: Logger.shared,
            settings: display.settings,
            eventCenter: center,
            localizationManager: localization,
            accountEnroller: enroller
        )
        presenter.didLoad(view: view)
    }

    func ready() async {
        presenter.didReceive(wallet: display.wallet)
        presenter.didRecieve(selectedCurrency: .defaultCurrency())
        await drain()
    }

    func drain() async {
        for _ in 0 ..< 3 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    func lastModel() throws -> ProfileViewModelProtocol {
        try XCTUnwrap(view.models.last)
    }
}
