import Foundation
import SoraFoundation
import SoraKeystore
import SSFModels

final class ProfilePresenter {
    private weak var view: ProfileViewProtocol?
    private var interactor: ProfileInteractorInputProtocol
    private var wireframe: ProfileWireframeProtocol
    private let logger: LoggerProtocol
    private let settings: SettingsManagerProtocol
    private let viewModelFactory: ProfileViewModelFactoryProtocol
    private let eventCenter: EventCenter
    private let irohaConnectPolicy: IrohaConnectReleasePolicy
    private let accountEnroller: UniversalWalletAccountEnrolling

    private var selectedWallet: MetaAccountModel?
    private var isAddingTonAccount = false
    private var selectedCurrency: Currency?
    private var balance: WalletBalanceInfo?
    private var missingAccountIssue: [ChainIssue] = []

    init(
        viewModelFactory: ProfileViewModelFactoryProtocol,
        interactor: ProfileInteractorInputProtocol,
        wireframe: ProfileWireframeProtocol,
        logger: LoggerProtocol,
        settings: SettingsManagerProtocol,
        eventCenter: EventCenter,
        localizationManager: LocalizationManagerProtocol,
        irohaConnectPolicy: IrohaConnectReleasePolicy = .production,
        accountEnroller: UniversalWalletAccountEnrolling = UniversalWalletAccountEnroller()
    ) {
        self.viewModelFactory = viewModelFactory
        self.interactor = interactor
        self.wireframe = wireframe
        self.logger = logger
        self.settings = settings
        self.eventCenter = eventCenter
        self.irohaConnectPolicy = irohaConnectPolicy
        self.accountEnroller = accountEnroller
        self.localizationManager = localizationManager

        self.eventCenter.add(
            observer: self,
            dispatchIn: .main
        )
    }

    private func receiveState() {
        guard
            let wallet = selectedWallet,
            let language = localizationManager?.selectedLanguage,
            let currency = selectedCurrency
        else { return }

        let viewModel = viewModelFactory.createProfileViewModel(
            from: wallet,
            locale: selectedLocale,
            language: language,
            currency: currency,
            balance: balance,
            missingAccountIssue: missingAccountIssue
        )
        let state = ProfileViewState.loaded(viewModel)
        DispatchQueue.main.async {
            self.view?.didReceive(state: state)
        }
    }
}

extension ProfilePresenter: ProfilePresenterProtocol {
    func didLoad(view: ProfileViewProtocol) {
        self.view = view
        interactor.setup(with: self)
    }

    func activateAccountDetails() {
        guard let wallet = selectedWallet else {
            return
        }
        wireframe.showAccountDetails(from: view, metaAccount: wallet)
    }

    func activateOption(_ option: ProfileOption) {
        switch option {
        case .previousData:
            wireframe.showPreviousData(from: view)
        case .emergencyMaterial:
            wireframe.showEmergencyMaterial(from: view)
        case .accountList:
            wireframe.showAccountSelection(from: view, moduleOutput: self)
        case .changePincode:
            wireframe.showPincodeChange(from: view)
        case .language:
            wireframe.showLanguageSelection(from: view)
        case .polkaswapDisclaimer:
            wireframe.showPolkaswapDisclaimer(from: view)
        case .about:
            wireframe.showAbout(from: view)
        case .currency:
            guard let selectedWallet = selectedWallet else { return }
            wireframe.showSelectCurrency(from: view, with: selectedWallet)
        case .biometry, .soundEffects, .hapticFeedback:
            break
        case .walletConnect:
            wireframe.showWalletConnect(from: view)
        case .networkAssets:
            guard let selectedWallet else { return }
            wireframe.showNetworkAssets(from: view, wallet: selectedWallet)
        case .tonConnect:
            guard let selectedWallet else { return }
            openTonConnect(for: selectedWallet)
        case .irohaConnect:
            guard irohaConnectPolicy.isEnabled else { return }
            wireframe.showIrohaConnect(from: view)
        }
    }

    func switcherValueChanged(isOn: Bool, index: Int) {
        let option = ProfileOption(rawValue: UInt(index))
        switch option {
        case .biometry:
            guard isOn else {
                settings.biometryEnabled = false
                return
            }
            // Biometrics stand in for the PIN once on, so turning them on needs the PIN first.
            wireframe.authorizeBiometryEnabling(from: view) { [weak self] authorized in
                guard let self = self else { return }
                if authorized {
                    self.settings.biometryEnabled = true
                }
                self.receiveState()
            }
            // The switch shows the stored setting, which stays off until the PIN is confirmed.
            receiveState()
        case .soundEffects:
            FWFeedbackSettings.shared.soundEnabled = isOn
        case .hapticFeedback:
            FWFeedbackSettings.shared.hapticsEnabled = isOn
            // A touch when it comes on, so the switch shows what it does.
            if isOn { FWFeedback.shared.play(.commit) }
        default:
            break
        }
    }

    func logout() {
        let removeTitle = R.string.localizable
            .profileLogoutTitle(preferredLanguages: selectedLocale.rLanguages)

        let removeAction = SheetAlertPresentableAction(
            title: removeTitle,
            button: UIFactory.default.createDestructiveButton()
        ) { [weak self] in
            guard let self = self else { return }
            self.wireframe.showCheckPincode(
                from: self.view,
                output: self
            )
        }

        let cancelTitle = R.string.localizable.commonCancel(preferredLanguages: selectedLocale.rLanguages)
        let cancelAction = SheetAlertPresentableAction(
            title: cancelTitle,
            button: UIFactory.default.createAccessoryButton()
        )

        let title = R.string.localizable
            .profileLogoutTitle(preferredLanguages: selectedLocale.rLanguages)
        let details = R.string.localizable
            .profileLogoutDescription(preferredLanguages: selectedLocale.rLanguages)
        let viewModel = SheetAlertPresentableViewModel(
            title: title,
            message: details,
            actions: [cancelAction, removeAction],
            closeAction: nil,
            icon: R.image.iconWarningBig()
        )

        wireframe.present(viewModel: viewModel, from: view)
    }
}

// MARK: - TonConnect

private extension ProfilePresenter {
    static func hasTonAccount(_ wallet: MetaAccountModel) -> Bool {
        !UniversalWalletAccountProvisioning.missingSlots(in: wallet).contains(.ton)
    }

    /// A wallet from an earlier release may not have its TON account yet. It is made from the
    /// phrase stored for the wallet, after the PIN or biometrics.
    func openTonConnect(for wallet: MetaAccountModel) {
        guard !Self.hasTonAccount(wallet) else {
            wireframe.showTonConnect(from: view)
            return
        }
        guard UniversalWalletStoredSeedAdopter.canAddAppOwnedAccounts(to: wallet) else {
            presentTonAccountUnsupported(for: wallet)
            return
        }
        guard !isAddingTonAccount else { return }

        wireframe.authorizeAddingAccounts(from: view) { [weak self] authorized in
            guard authorized, let self, let current = self.selectedWallet, current.metaId == wallet.metaId else {
                return
            }
            self.addTonAccount(to: current)
        }
    }

    func addTonAccount(to wallet: MetaAccountModel) {
        // The pass that follows every unlock may have added it already.
        guard !Self.hasTonAccount(wallet) else {
            wireframe.showTonConnect(from: view)
            return
        }

        isAddingTonAccount = true
        let loadingView = view as? LoadableViewProtocol
        loadingView?.didStartLoading()
        accountEnroller.addMissingAccounts(to: wallet) { [weak self, weak loadingView] result in
            loadingView?.didStopLoading()
            self?.didAddTonAccount(to: wallet, result: result)
        }
    }

    func didAddTonAccount(to wallet: MetaAccountModel, result: Result<MetaAccountModel, Error>) {
        isAddingTonAccount = false
        if case let .success(savedWallet) = result {
            eventCenter.notify(with: MetaAccountModelChangedEvent(account: savedWallet))
        }
        guard let current = selectedWallet, current.metaId == wallet.metaId else { return }

        switch result {
        case let .success(savedWallet) where Self.hasTonAccount(savedWallet):
            // The event above shows the new state.
            selectedWallet = savedWallet
            wireframe.showTonConnect(from: view)
        case .success:
            presentTonAccountFailure(CommonError.undefined)
        case .failure where Self.hasTonAccount(current):
            wireframe.showTonConnect(from: view)
        case let .failure(error) where ChainAssetListPresenter.requiresUniversalWalletRecoveryImport(for: error):
            presentWalletPhraseRequired(for: current)
        case let .failure(error):
            logger.error("TON account was not added: \(error.localizedDescription)")
            presentTonAccountFailure(
                ChainAssetListPresenter.presentableStoredSeedAdoptionError(error, locale: selectedLocale)
            )
        }
    }

    func presentTonAccountFailure(_ error: Error) {
        _ = wireframe.present(error: error, from: view, locale: selectedLocale)
    }

    /// Nothing stored derives the account. The wallet's own phrase, checked against the wallet, adds it.
    func presentWalletPhraseRequired(for wallet: MetaAccountModel) {
        let viewModel = ChainAssetListPresenter.makeUniversalWalletRecoveryViewModel(
            locale: selectedLocale,
            importWalletPhrase: { [weak self] in
                self?.wireframe.showWalletPhraseImport(from: self?.view, wallet: wallet)
            },
            openWalletList: { [weak self] in
                self?.showWalletList()
            }
        )
        wireframe.present(viewModel: viewModel, from: view)
    }

    func presentTonAccountUnsupported(for wallet: MetaAccountModel) {
        let viewModel = ChainAssetListPresenter.makeUniversalWalletUnsupportedViewModel(
            wallet: wallet,
            locale: selectedLocale,
            message: R.string.localizable.tonAccountUnsupportedMessage(
                preferredLanguages: selectedLocale.rLanguages
            ),
            openWalletList: { [weak self] in
                self?.showWalletList()
            }
        )
        wireframe.present(viewModel: viewModel, from: view)
    }

    func showWalletList() {
        wireframe.showAccountSelection(from: view, moduleOutput: self)
    }
}

extension ProfilePresenter: CheckPincodeModuleOutput {
    func close(view: ControllerBackedProtocol?) {
        wireframe.close(view: view)
    }

    func didCheck() {
        interactor.logout { [weak self] in
            DispatchQueue.main.async {
                self?.wireframe.logout(from: self?.view)
                self?.eventCenter.notify(with: LogoutEvent())
            }
        }
    }
}

extension ProfilePresenter: ProfileInteractorOutputProtocol {
    func didReceive(wallet: MetaAccountModel) {
        if selectedWallet?.metaId != wallet.metaId {
            balance = nil
            missingAccountIssue = []
        }
        selectedWallet = wallet
        receiveState()
    }

    func didReceiveUserDataProvider(error: Error) {
        logger.debug("Did receive user data provider \(error)")

        if !wireframe.present(error: error, from: view, locale: selectedLocale) {
            _ = wireframe.present(
                error: CommonError.undefined,
                from: view,
                locale: selectedLocale
            )
        }
    }

    func didRecieve(selectedCurrency: Currency) {
        self.selectedCurrency = selectedCurrency
        receiveState()
    }

    func didReceiveWalletBalances(_ balances: Result<[MetaAccountId: WalletBalanceInfo], Error>) {
        switch balances {
        case let .success(balances):
            if let wallet = selectedWallet {
                balance = balances[wallet.metaId]
                DispatchQueue.main.async {
                    self.receiveState()
                }
            }
        case let .failure(error):
            logger.error("WalletsManagmentPresenter error: \(error.localizedDescription)")
        }
    }

    func didReceiveMissingAccount(issues: [ChainIssue]) {
        missingAccountIssue = issues
        receiveState()
    }
}

extension ProfilePresenter: Localizable {
    func applyLocalization() {
        if view?.isSetup == true {
            receiveState()
        }
    }
}

extension ProfilePresenter: EventVisitorProtocol {
    func processMetaAccountChanged(event: MetaAccountModelChangedEvent) {
        guard selectedWallet?.metaId == event.account.metaId else { return }
        selectedWallet = event.account
        if selectedCurrency != event.account.selectedCurrency {
            // The interactor hands the currency back, which shows the new state.
            interactor.update(currency: event.account.selectedCurrency)
        } else {
            receiveState()
        }
    }
}

extension ProfilePresenter: WalletsManagmentModuleOutput {
    func showAddNewWallet() {
        wireframe.showCreateNewWallet(from: view)
    }

    func showImportWallet(defaultSource: AccountImportSource) {
        wireframe.showImportWallet(defaultSource: defaultSource, from: view)
    }

    func showImportGoogle() {
        wireframe.showBackupSelectWallet(from: view)
    }

    func showGetPreinstalledWallet() {
        wireframe.showGetPreinstalledWallet(from: view)
    }
}
