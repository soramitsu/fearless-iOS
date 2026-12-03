import Foundation
import SoraFoundation
import SSFModels
import SSFCloudStorage

protocol BackupWalletViewInput: ControllerBackedProtocol, HiddableBarWhenPushed, LoadableViewProtocol {
    func didReceive(viewModel: ProfileViewModelProtocol)
}

protocol BackupWalletInteractorInput: AnyObject {
    func setup(with output: BackupWalletInteractorOutput)
    func removeBackupFromGoogle()
    func viewDidAppear()
}

final class BackupWalletPresenter {
    // MARK: Private properties

    private weak var view: BackupWalletViewInput?
    private let router: BackupWalletRouterInput
    private let interactor: BackupWalletInteractorInput

    private let logger: LoggerProtocol
    private let wallet: MetaAccountModel
    private var viewModelFactory: BackupWalletViewModelFactoryProtocol

    private var balanceInfo: WalletBalanceInfo?
    private var chains: [ChainModel] = []
    private var exportOptions: [ExportOption] = []
    private var backupAccounts: [OpenBackupAccount]?
    private var googleAuthorized = false
    private var backupIsCompleted = false
    private var replacedAccountAlertDidShown = false
    private var runWalletDetailsFlow = false

    // MARK: - Constructors

    init(
        wallet: MetaAccountModel,
        interactor: BackupWalletInteractorInput,
        router: BackupWalletRouterInput,
        logger: LoggerProtocol,
        localizationManager: LocalizationManagerProtocol,
        viewModelFactory: BackupWalletViewModelFactoryProtocol
    ) {
        self.wallet = wallet
        self.interactor = interactor
        self.router = router
        self.logger = logger
        self.viewModelFactory = viewModelFactory

        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func provideViewModel() {
        let viewModel = viewModelFactory.createViewModel(
            from: wallet,
            locale: selectedLocale,
            balance: balanceInfo,
            exportOptions: exportOptions,
            backupAccounts: backupAccounts
        )
        DispatchQueue.main.async {
            self.view?.didReceive(viewModel: viewModel)
        }
    }

    private func startBackup(with option: BackupWalletOptions) {
        let accounts = prepareChainAccountInfos()
        let flow: ExportFlow = .multiple(wallet: wallet, accounts: accounts)
        switch option {
        case .phrase:
            router.showMnemonicExport(flow: flow, from: view)
        case .seed:
            router.showSeedExport(flow: flow, from: view)
        case .json:
            router.showKeystoreExport(flow: flow, from: view)
        case .backupGoogle, .removeGoogle:
            let address42 = wallet.backupAddress
            if backupAccounts.or([]).contains(where: { $0.address == address42 }) {
                removeBackupFromGoogle()
            } else if let reason = GoogleDriveBackupContent.unsupportedReason(for: wallet) {
                showGoogleBackupUnavailable(reason: reason)
            } else {
                router.showCreatePassword(
                    wallet: wallet,
                    accounts: accounts,
                    options: exportOptions,
                    from: view,
                    moduleOutput: self
                )
            }
        }
    }

    /// Explains before a password is chosen why this wallet cannot go to Google Drive, and
    /// offers the backups that do hold it.
    private func showGoogleBackupUnavailable(reason: BackupCreatePasswordError) {
        let languages = selectedLocale.rLanguages
        let message: String
        switch reason {
        case .nativeTonWalletNotSupported:
            message = R.string.localizable.backupGoogleTonUnsupportedMessage(preferredLanguages: languages)
        default:
            message = R.string.localizable.backupGoogleSubstrateUnsupportedMessage(preferredLanguages: languages)
        }

        // The export opens once the sheet is gone; it starts with an authorization screen.
        var chosenOption: BackupWalletOptions?
        let actions = exportOptions.map { exportOption -> SheetAlertPresentableAction in
            let option = BackupWalletOptions(exportOptions: exportOption)
            let title: String
            switch option {
            case .seed:
                title = R.string.localizable.backupWalletSeed(preferredLanguages: languages)
            case .json:
                title = R.string.localizable.backupWalletJson(preferredLanguages: languages)
            default:
                title = R.string.localizable.backupRisksWarningsContinueButton(preferredLanguages: languages)
            }
            return SheetAlertPresentableAction(
                title: title,
                style: .pinkBackgroundWhiteText,
                button: UIFactory.default.createMainActionButton()
            ) {
                chosenOption = option
            }
        }

        let viewModel = SheetAlertPresentableViewModel(
            title: R.string.localizable.backupGoogleNotCreatedTitle(preferredLanguages: languages),
            message: message,
            actions: actions,
            closeAction: R.string.localizable.commonClose(preferredLanguages: languages),
            dismissCompletion: { [weak self] in
                guard let option = chosenOption else {
                    return
                }
                self?.startBackup(with: option)
            }
        )
        router.present(viewModel: viewModel, from: view)
    }

    private func prepareChainAccountInfos() -> [ChainAccountInfo] {
        let chainAccountsInfo = chains.compactMap { chain -> ChainAccountInfo? in
            guard let accountResponse = wallet.fetch(for: chain.accountRequest()), !accountResponse.isChainAccount else {
                return nil
            }
            return ChainAccountInfo(
                chain: chain,
                account: accountResponse
            )
        }.compactMap { $0 }
        return chainAccountsInfo
    }

    private func removeBackupFromGoogle() {
        let closeActionTitle = R.string.localizable
            .commonCancel(preferredLanguages: selectedLocale.rLanguages)
        let closeAction = SheetAlertPresentableAction(title: closeActionTitle)

        let delecteActionTitle = R.string.localizable
            .connectionDeleteConfirm(preferredLanguages: selectedLocale.rLanguages)
        let deleteAction = SheetAlertPresentableAction(
            title: delecteActionTitle,
            style: .pinkBackgroundWhiteText,
            button: UIFactory.default.createMainActionButton()
        ) { [weak self] in
            self?.view?.didStartLoading()
            self?.interactor.removeBackupFromGoogle()
        }
        let action = [closeAction, deleteAction]
        let alertTitle = R.string.localizable
            .commonConfirmTitle(preferredLanguages: selectedLocale.rLanguages)
        let alertMessage = R.string.localizable
            .backupWalletDeleteMessage(preferredLanguages: selectedLocale.rLanguages)
        let alertViewModel = SheetAlertPresentableViewModel(
            title: alertTitle,
            message: alertMessage,
            actions: action,
            closeAction: nil,
            actionAxis: .horizontal
        )
        router.present(viewModel: alertViewModel, from: view)
    }

    private func showGoogleIssueAlert() {
        let title = R.string.localizable
            .noAccessToGoogle(preferredLanguages: selectedLocale.rLanguages)
        let retryTitle = R.string.localizable
            .tryAgain(preferredLanguages: selectedLocale.rLanguages)
        let retryAction = SheetAlertPresentableAction(
            title: retryTitle,
            style: .pinkBackgroundWhiteText,
            button: UIFactory.default.createMainActionButton()
        ) { [weak self] in
            self?.interactor.viewDidAppear()
        }
        let viewModel = SheetAlertPresentableViewModel(
            title: title,
            message: nil,
            actions: [retryAction],
            closeAction: nil,
            dismissCompletion: nil
        )
        router.present(
            viewModel: viewModel,
            from: view
        )
    }

    private func showDelete(error: Error) {
        var presentingError: ConvenienceError?
        if let error = error as? FearlessExtensionError {
            switch error {
            case .cantRemoveExtensionBackup:
                let title = R.string.localizable.commonWarning(preferredLanguages: selectedLocale.rLanguages)
                let message = R.string.localizable
                    .removeBackupExtensionErrorMessage(preferredLanguages: selectedLocale.rLanguages)
                let closeAction = R.string.localizable.commonClose(preferredLanguages: selectedLocale.rLanguages)
                router.present(message: message, title: title, closeAction: closeAction, from: view, actions: [])
            case .backupNotFound:
                presentingError = ConvenienceError(error: error.localizedDescription)
            }
        } else {
            presentingError = ConvenienceError(error: error.localizedDescription)
        }
        guard let presentingError = presentingError else {
            return
        }
        router.present(error: presentingError, from: view, locale: selectedLocale)
    }

    private func showReplacedAccountAlert() {
        let accountsNotRestored = GoogleDriveBackupContent.accountsNotRestored(from: wallet)
        let message: String
        if accountsNotRestored.count == 1,
           let chainAccount = accountsNotRestored.first,
           let chain = chains.first(where: { $0.chainId == chainAccount.chainId }),
           let address = UniversalWalletChainAccountSupport.address(
               for: chainAccount.chainId,
               publicKey: chainAccount.publicKey
           ) ?? (try? chainAccount.accountId.toAddress(using: chain.chainFormat)) {
            message = R.string.localizable
                .backupWalletReplaceAccountsAlert(chain.name, address, preferredLanguages: selectedLocale.rLanguages)
        } else {
            message = R.string.localizable
                .backupWalletReplaceSeveralAlert(preferredLanguages: selectedLocale.rLanguages)
        }

        let walletDetailsActions = SheetAlertPresentableAction(
            title: R.string.localizable.backupChainAccount(preferredLanguages: selectedLocale.rLanguages),
            style: .pinkBackgroundWhiteText,
            button: UIFactory.default.createMainActionButton()
        ) { [weak self] in
            guard let self = self else { return }
            self.runWalletDetailsFlow = true
            self.showReplacedAccountScreen()
        }

        let viewModel = SheetAlertPresentableViewModel(
            title: R.string.localizable.commonWarning(preferredLanguages: selectedLocale.rLanguages),
            message: message,
            actions: [walletDetailsActions],
            closeAction: nil,
            dismissCompletion: { [weak self] in
                self?.replacedAccountAlertDidShown = true
                guard self?.runWalletDetailsFlow == false else {
                    return
                }
                self?.viewDidAppear()
            }
        )
        router.present(
            viewModel: viewModel,
            from: view
        )
    }

    private func showReplacedAccountScreen() {
        router.showWalletDetails(
            wallet: wallet,
            from: view
        )
    }
}

// MARK: - BackupWalletViewOutput

extension BackupWalletPresenter: BackupWalletViewOutput {
    func didTapEncryptedBackup() {
        WalletBackupNavigation.present(from: view, wallet: wallet)
    }

    func viewDidAppear() {
        if backupIsCompleted {
            let text = R.string.localizable
                .backupWalletBackupGoogle(preferredLanguages: selectedLocale.rLanguages)
            router.presentSuccessNotification(text, from: view)
            backupIsCompleted = false
        }
        // Bitcoin, Solana and Taira accounts come back with the wallet's own phrase or seed;
        // only accounts imported for one network need a backup of their own.
        if GoogleDriveBackupContent.accountsNotRestored(from: wallet).isNotEmpty,
           !googleAuthorized,
           !replacedAccountAlertDidShown {
            showReplacedAccountAlert()
            return
        }
        guard !googleAuthorized else {
            return
        }
        view?.didStartLoading()
        interactor.viewDidAppear()
    }

    func backButtonDidTapped() {
        router.dismiss(view: view)
    }

    func didSelectRowAt(_ indexPath: IndexPath) {
        guard indexPath.section == 1 else {
            return
        }
        if
            let exportOption = exportOptions[safe: indexPath.row] {
            let backupOptions = BackupWalletOptions(exportOptions: exportOption)
            startBackup(with: backupOptions)
        } else if indexPath.row == exportOptions.count, backupAccounts != nil {
            startBackup(with: .backupGoogle)
        }
    }

    func didLoad(view: BackupWalletViewInput) {
        self.view = view
        interactor.setup(with: self)
        provideViewModel()
    }
}

// MARK: - BackupWalletInteractorOutput

extension BackupWalletPresenter: BackupWalletInteractorOutput {
    func didReceiveRemove(result: Result<Void, Error>) {
        view?.didStopLoading()
        switch result {
        case .success:
            let text = R.string.localizable
                .commonDone(preferredLanguages: selectedLocale.rLanguages)
            router.presentSuccessNotification(text, from: view)

            let address42 = wallet.backupAddress
            backupAccounts?.removeAll(where: { $0.address == address42 })
            provideViewModel()
        case let .failure(failure):
            showDelete(error: failure)
        }
    }

    func didReceiveBackupAccounts(result: Result<[SSFCloudStorage.OpenBackupAccount], Error>) {
        view?.didStopLoading()
        switch result {
        case let .success(accounts):
            googleAuthorized = true
            backupAccounts = accounts
        case let .failure(failure):
            googleAuthorized = false
            backupAccounts = nil
            logger.error(failure.localizedDescription)
            if failure as? GoogleDrivePasskeyBackupError == .unavailableConfiguration {
                // This build has no cloud provider. End loading and leave local export rows usable.
                googleAuthorized = true
            } else {
                showGoogleIssueAlert()
            }
        }
        provideViewModel()
    }

    func didReceive(error: Error) {
        logger.customError(error)
    }

    func didReceive(chains: [SSFModels.ChainModel]) {
        self.chains = chains
    }

    func didReceive(options: [ExportOption]) {
        exportOptions = options
        provideViewModel()
    }

    func didReceiveBalances(result: WalletBalancesResult) {
        switch result {
        case let .success(balanceInfos):
            balanceInfo = balanceInfos[wallet.identifier]
            provideViewModel()
        case let .failure(error):
            logger.customError(error)
        }
    }
}

// MARK: - Localizable

extension BackupWalletPresenter: Localizable {
    func applyLocalization() {
        guard view != nil else { return }
        provideViewModel()
    }
}

// MARK: - BackupCreatePasswordModuleOutput

extension BackupWalletPresenter: BackupCreatePasswordModuleOutput {
    func backupDidComplete() {
        backupIsCompleted = true
        interactor.viewDidAppear()
    }
}

extension BackupWalletPresenter: BackupWalletModuleInput {}
