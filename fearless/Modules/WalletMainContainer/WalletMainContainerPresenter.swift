import Foundation
import SoraFoundation
import SSFModels
import SSFQRService
import SSFUtils
import UIKit

final class WalletMainContainerPresenter {
    // MARK: Private properties

    private weak var balanceInfoModuleInput: BalanceInfoModuleInput?
    private weak var assetListModuleInput: ChainAssetListModuleInput?
    private weak var nftModuleInput: MainNftContainerModuleInput?
    private weak var view: WalletMainContainerViewInput?
    private let router: WalletMainContainerRouterInput
    private let interactor: WalletMainContainerInteractorInput

    private var wallet: MetaAccountModel
    private let viewModelFactory: WalletMainContainerViewModelFactoryProtocol

    // MARK: - State

    private var selectedChains: [ChainModel]?
    private var availableChains: [ChainModel]?
    private var selectedNetworkManagmentFilter: NetworkManagmentFilter?
    private var pendingStoredRecordsNotices: [StoredWalletRecordsNotice] = []
    /// Universal accounts the selected wallet's password does not protect yet, until the
    /// once-per-wallet notice about them is shown.
    private var pendingPasswordNoticeAccounts: [UniversalWalletNoPasswordAccount] = []
    /// Funds that reached watched old addresses, shown after the other notices.
    private var pendingOldAddressArrivals: [UniversalWalletOldAddressArrival] = []
    /// The selected wallet may take the recovery-phrase check (offered once, last in the queue).
    private var pendingRecoveryCheckWallet: MetaAccountModel?
    /// Switch is checking balances; its outcome shows before the arrivals that wait meanwhile.
    private var isSwitchingNoPasswordAccounts = false
    private var pendingSwitchOutcome: (
        outcomes: [UniversalWalletSlot: UniversalWalletSwitchOutcome],
        accounts: [UniversalWalletNoPasswordAccount]
    )?
    private let updateSecurityNotice: UpdateSecurityNoticeTracking
    private let operatingSystemSecurityNotice: OperatingSystemSecurityNoticeTracking
    /// The update or iOS notice is showing; the other notices wait until it is closed.
    private var isUpdateSecurityNoticeActive = false

    // MARK: - Constructors

    init(
        balanceInfoModuleInput: BalanceInfoModuleInput?,
        assetListModuleInput: ChainAssetListModuleInput?,
        nftModuleInput: MainNftContainerModuleInput?,
        wallet: MetaAccountModel,
        viewModelFactory: WalletMainContainerViewModelFactoryProtocol,
        interactor: WalletMainContainerInteractorInput,
        router: WalletMainContainerRouterInput,
        updateSecurityNotice: UpdateSecurityNoticeTracking,
        operatingSystemSecurityNotice: OperatingSystemSecurityNoticeTracking,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.balanceInfoModuleInput = balanceInfoModuleInput
        self.assetListModuleInput = assetListModuleInput
        self.nftModuleInput = nftModuleInput
        self.wallet = wallet
        self.viewModelFactory = viewModelFactory
        self.interactor = interactor
        self.router = router
        self.updateSecurityNotice = updateSecurityNotice
        self.operatingSystemSecurityNotice = operatingSystemSecurityNotice

        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private var walletRevision = 0

    private func provideViewModel() {
        guard let owner = view else { return }
        let revision = walletRevision
        let viewModel = viewModelFactory.buildViewModel(
            selectedFilter: selectedNetworkManagmentFilter ?? .all,
            selectedChains: selectedChains ?? [],
            selectedMetaAccount: wallet,
            locale: selectedLocale
        )
        DispatchQueue.main.async { [weak self, weak owner] in
            guard let self, let owner, self.view === owner, self.walletRevision == revision else { return }
            owner.didReceiveViewModel(viewModel)
        }
    }

    private func walletConnect(with uri: String) {
        Task {
            do {
                try await interactor.walletConnect(uri: uri)
            } catch {
                _ = await MainActor.run(body: {
                    router.present(error: error, from: view, locale: selectedLocale)
                })
            }
        }
    }
}

// MARK: - WalletMainContainerViewOutput

extension WalletMainContainerPresenter: WalletMainContainerViewOutput {
    func addressDidCopied() {
        router.presentStatus(
            with: AddressCopiedEvent(locale: selectedLocale),
            animated: true
        )
    }

    func didLoad(view: WalletMainContainerViewInput) {
        self.view = view
        interactor.setup(with: self)
        provideViewModel()

        if updateSecurityNotice.isPending {
            isUpdateSecurityNoticeActive = true
            presentUpdateSecurityNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
        } else if operatingSystemSecurityNotice.isPending {
            isUpdateSecurityNoticeActive = true
            presentOperatingSystemSecurityNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
        }
    }

    func didTapOnSwitchWallet() {
        router.showWalletManagment(from: view, moduleOutput: self)
    }

    func didTapOnQR() {
        router.showScanQr(from: view, moduleOutput: self)
    }

    func didTapSearch() {
        router.showSearch(from: view, wallet: wallet)
    }

    func didTapSelectNetwork() {
        router.showSelectNetwork(
            from: view,
            wallet: wallet,
            delegate: nil
        )
    }

    func didTapOnBalance() {
        router.showSelectCurrency(
            from: view,
            wallet: wallet
        )
    }

    func didTapHomeAction(_ action: WalletHomeAction) {
        switch action {
        case .send:
            router.showSendHome(from: view)
        case .receive, .buy:
            router.showAssetPicker(from: view, wallet: wallet, action: action, output: self)
        case .swap:
            router.showSwap(from: view)
        }
    }
}

// MARK: - SelectAssetModuleOutput

extension WalletMainContainerPresenter: SelectAssetModuleOutput {
    func assetSelection(didCompleteWith chainAsset: ChainAsset?, contextTag: Int?) {
        guard let chainAsset = chainAsset, let action = contextTag.flatMap(WalletHomeAction.init(rawValue:)) else {
            return
        }
        // The picker dismisses itself right after answering; the next screen opens once it has gone.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            switch action {
            case .receive:
                self.router.showReceive(from: self.view, wallet: self.wallet, chainAsset: chainAsset)
            case .buy:
                let purchases = PortfolioFundingPolicy.purchaseActions(for: chainAsset, wallet: self.wallet)
                if purchases.count == 1, let purchase = purchases.first {
                    self.router.showPurchase(from: self.view, action: purchase)
                } else {
                    // Several providers: the token's own page has the Buy button that lists them.
                    self.router.showAssetDetails(from: self.view, chainAsset: chainAsset)
                }
            case .send, .swap:
                break
            }
        }
    }
}

// MARK: - WalletMainContainerInteractorOutput

extension WalletMainContainerPresenter: WalletMainContainerInteractorOutput {
    func didReceive(syncUpdate: WalletSyncUpdate) {
        view?.didReceive(syncUpdate: syncUpdate)
    }

    func didReceiveSelected(tuple: (select: NetworkManagmentFilter, chains: [SSFModels.ChainModel])) {
        let chains = tuple.chains
        var selectedChains: [ChainModel] = []
        var filters: [ChainAssetsFetching.Filter] = []

        switch tuple.select {
        case let .chain(id):
            guard let chain = chains.first(where: { $0.chainId == id }) else {
                return
            }
            selectedChains = [chain]
            filters.append(.chainId(chain.chainId))
        case .all:
            selectedChains = chains
        case .popular:
            selectedChains = chains.filter { $0.rank != nil }
            filters.append(.chainIds(selectedChains.map { $0.chainId }))
        case .favourite:
            selectedChains = chains.filter { wallet.favouriteChainIds.contains($0.chainId) == true }
            filters.append(.chainIds(selectedChains.map { $0.chainId }))
        }
        selectedNetworkManagmentFilter = tuple.select
        availableChains = chains
        self.selectedChains = selectedChains

        provideViewModel()

        assetListModuleInput?.updateChainAssets(
            using: filters,
            sorts: [],
            networkFilter: tuple.select
        )
        nftModuleInput?.didSelect(chains: selectedChains)
    }

    func didReceiveError(_ error: Error) {
        router.present(error: error, from: view, locale: selectedLocale)
    }

    func didReceiveAccount(_ account: MetaAccountModel) {
        walletRevision &+= 1
        wallet = account
        if selectedNetworkManagmentFilter?.isFavouriteFilter == true, let chains = availableChains {
            didReceiveSelected(tuple: (.favourite, chains))
        } else {
            provideViewModel()
        }

        balanceInfoModuleInput?.replace(infoType: .networkManagement(wallet: account))
    }

    func didReceiveControllerAccountIssue(issue: ControllerAccountIssue, hasStashItem: Bool) {
        guard let owner = view else { return }
        let action = SheetAlertPresentableAction(
            title: R.string.localizable.controllerAccountIssueAction(preferredLanguages: selectedLocale.rLanguages),
            style: .pinkBackgroundWhiteText
        ) { [weak self, weak owner] in
            guard let strongSelf = self, let owner = owner, strongSelf.view === owner else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak strongSelf, weak owner] in
                guard let strongSelf = strongSelf, let owner = owner, strongSelf.view === owner else { return }
                if hasStashItem {
                    strongSelf.router.showControllerAccountFlow(
                        from: owner,
                        chainAsset: issue.chainAsset,
                        wallet: issue.wallet
                    )
                } else {
                    strongSelf.router.showMainStaking(from: owner)
                }
            }
        }

        router.present(
            message: R.string.localizable.stakingControllerDeprecatedDescription(
                issue.chainAsset.chain.name,
                preferredLanguages: selectedLocale.rLanguages
            ),
            title: R.string.localizable.commonImportant(preferredLanguages: selectedLocale.rLanguages),
            closeAction: nil,
            from: owner,
            actions: [action]
        )
    }

    func didReceiveStashAccountIssue(address: String) {
        guard let owner = view else { return }
        let action = SheetAlertPresentableAction(
            title: R.string.localizable.stashAccountIssueAction(
                preferredLanguages: selectedLocale.rLanguages
            ),
            style: .pinkBackgroundWhiteText
        ) { [weak self, weak owner] in
            guard let strongSelf = self, let owner = owner, strongSelf.view === owner else { return }
            strongSelf.router.showImportWallet(defaultSource: .mnemonic, from: owner)
        }

        router.present(
            message: R.string.localizable.stashAccountIssueMessage(
                address,
                preferredLanguages: selectedLocale.rLanguages
            ),
            title: R.string.localizable.commonImportant(preferredLanguages: selectedLocale.rLanguages),
            closeAction: nil,
            from: owner,
            actions: [action]
        )
    }

    func didReceiveNftAvailability(isNftAvailable: Bool) {
        view?.didReceiveNftAvailability(isNftAvailable: isNftAvailable)
    }

    func didReceiveStoredWalletRecordsNotices(_ notices: [StoredWalletRecordsNotice]) {
        pendingStoredRecordsNotices = notices
        presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
    }

    func didReceiveUniversalWalletNoPasswordAccounts(_ accounts: [UniversalWalletNoPasswordAccount]) {
        pendingPasswordNoticeAccounts = accounts
        presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
    }

    func didReceiveUniversalWalletOldAddressArrivals(_ arrivals: [UniversalWalletOldAddressArrival]) {
        pendingOldAddressArrivals = arrivals
        presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
    }

    func didReceiveRecoveryCheckOffer(for wallet: MetaAccountModel) {
        guard wallet.metaId == self.wallet.metaId else {
            return
        }
        pendingRecoveryCheckWallet = wallet
        presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
    }

    func didReceiveUniversalWalletSwitchOutcomes(
        _ outcomes: [UniversalWalletSlot: UniversalWalletSwitchOutcome],
        for accounts: [UniversalWalletNoPasswordAccount]
    ) {
        isSwitchingNoPasswordAccounts = false
        pendingSwitchOutcome = (outcomes, accounts)
        presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
    }
}

// MARK: - Stored wallet records notices

private struct StoredRecordsNoticeContent {
    let title: String
    let message: String
    let actions: [SheetAlertPresentableAction]
}

private enum StoredRecordsNoticeConstants {
    static let presentationRetries = 5
    static let retryDelay: TimeInterval = 1
}

/// How a startup notice ended.
enum StartupNoticeOutcome {
    case closed
    case interrupted
    case notPresented
}

private extension WalletMainContainerPresenter {
    /// Shows the pending notices one after another. A notice counts as shown only once the
    /// user has closed it; one that could not be presented stays pending for the next launch.
    func presentNextStoredRecordsNotice(retriesLeft: Int) {
        // The update notice goes first; these follow once it is closed.
        guard !isUpdateSecurityNoticeActive else {
            return
        }
        guard let notice = pendingStoredRecordsNotices.first else {
            presentPasswordNotice(retriesLeft: retriesLeft)
            return
        }

        guard
            let controller = view?.controller,
            controller.viewIfLoaded?.window != nil,
            controller.presentedViewController == nil
        else {
            guard retriesLeft > 0 else {
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + StoredRecordsNoticeConstants.retryDelay) { [weak self] in
                self?.presentNextStoredRecordsNotice(retriesLeft: retriesLeft - 1)
            }
            return
        }

        // The sheet closes before its action runs, so the next screen opens once it is gone.
        var followUp: (() -> Void)?
        let content = storedRecordsNoticeContent(for: notice) { followUp = $0 }
        let viewModel = SheetAlertPresentableViewModel(
            title: content.title,
            message: content.message,
            actions: content.actions,
            closeAction: R.string.localizable.commonClose(preferredLanguages: selectedLocale.rLanguages),
            dismissCompletion: { [weak self] in
                self?.interactor.acknowledge(notice)
                self?.pendingStoredRecordsNotices.removeAll { $0 == notice }

                if let followUp {
                    followUp()
                } else {
                    self?.presentNextStoredRecordsNotice(
                        retriesLeft: StoredRecordsNoticeConstants.presentationRetries
                    )
                }
            },
            icon: R.image.iconWarningBig()
        )

        router.present(viewModel: viewModel, from: view)
    }

    /// Like the stored-record notices, it counts as shown only once the user has closed it;
    /// one that could not be presented stays pending for the next launch.
    func presentUpdateSecurityNotice(retriesLeft: Int) {
        guard
            let controller = view?.controller,
            controller.viewIfLoaded?.window != nil,
            controller.presentedViewController == nil
        else {
            guard retriesLeft > 0 else {
                finishUpdateSecurityNotice(.notPresented)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + StoredRecordsNoticeConstants.retryDelay) { [weak self] in
                self?.presentUpdateSecurityNotice(retriesLeft: retriesLeft - 1)
            }
            return
        }

        let viewModel = SheetAlertPresentableViewModel.updateSecurityNotice(locale: selectedLocale) { [weak self] in
            self?.finishUpdateSecurityNotice(.closed)
        }

        router.presentNotice(
            viewModel: viewModel,
            onInterrupted: { [weak self] in self?.finishUpdateSecurityNotice(.interrupted) },
            from: view
        )
    }

    /// The last notices: Switch's outcome, then universal accounts the wallet's password does not
    /// protect yet, then funds at watched addresses. Like the others each counts as shown once the
    /// user has closed it.
    func presentPasswordNotice(retriesLeft: Int) {
        if pendingSwitchOutcome != nil {
            presentSwitchOutcome(retriesLeft: retriesLeft)
            return
        }
        // Switch is still checking balances: its outcome comes before the notices after it.
        guard !isSwitchingNoPasswordAccounts else {
            return
        }
        guard !pendingPasswordNoticeAccounts.isEmpty else {
            presentOldAddressArrivals(retriesLeft: retriesLeft)
            return
        }
        guard
            let controller = view?.controller,
            controller.viewIfLoaded?.window != nil,
            controller.presentedViewController == nil
        else {
            guard retriesLeft > 0 else {
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + StoredRecordsNoticeConstants.retryDelay) { [weak self] in
                self?.presentPasswordNotice(retriesLeft: retriesLeft - 1)
            }
            return
        }

        let accounts = pendingPasswordNoticeAccounts
        pendingPasswordNoticeAccounts = []
        var followUp: (() -> Void)?
        let viewModel = UniversalWalletPasswordNotice.notice(
            for: accounts,
            locale: selectedLocale,
            onSwitch: { [weak self] in
                followUp = {
                    self?.isSwitchingNoPasswordAccounts = true
                    self?.interactor.switchNoPasswordAccounts(accounts)
                }
            },
            onCopy: { [weak self] account in
                followUp = {
                    UIPasteboard.general.string = account.newAddress
                    self?.addressDidCopied()
                }
            },
            onDismiss: { [weak self] in
                guard let self else { return }
                self.interactor.acknowledgeUniversalWalletPasswordNotice()
                // A check while this was open may have queued the same accounts again.
                self.pendingPasswordNoticeAccounts.removeAll(where: accounts.contains)
                followUp?()
                // Notices that came in meanwhile follow it, after Switch's outcome when it switches.
                self.presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
            }
        )
        router.present(viewModel: viewModel, from: view)
    }

    func presentSwitchOutcome(retriesLeft: Int) {
        guard let outcome = pendingSwitchOutcome else {
            return
        }
        guard
            let controller = view?.controller,
            controller.viewIfLoaded?.window != nil,
            controller.presentedViewController == nil
        else {
            guard retriesLeft > 0 else {
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + StoredRecordsNoticeConstants.retryDelay) { [weak self] in
                self?.presentSwitchOutcome(retriesLeft: retriesLeft - 1)
            }
            return
        }

        pendingSwitchOutcome = nil
        let viewModel = UniversalWalletPasswordNotice.outcomes(
            outcome.outcomes, for: outcome.accounts, locale: selectedLocale
        ) { [weak self] in
            self?.presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
        }
        router.present(viewModel: viewModel, from: view)
    }

    /// Step 1 of the recovery-phrase check, after every other notice: one action, one warning.
    /// Showing it records the one offer for this wallet, so a sheet the app lock or anything else
    /// closes is never shown again; "Not now" leaves the wallet as it is.
    func presentRecoveryCheckOffer(retriesLeft: Int) {
        guard let candidate = pendingRecoveryCheckWallet else {
            return
        }
        guard candidate.metaId == wallet.metaId else {
            pendingRecoveryCheckWallet = nil
            return
        }
        guard
            let controller = view?.controller,
            controller.viewIfLoaded?.window != nil,
            controller.presentedViewController == nil
        else {
            guard retriesLeft > 0 else {
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + StoredRecordsNoticeConstants.retryDelay) { [weak self] in
                self?.presentRecoveryCheckOffer(retriesLeft: retriesLeft - 1)
            }
            return
        }

        pendingRecoveryCheckWallet = nil
        // Checked again as it is shown (the flag may have gone off, or a second queued check may
        // already have shown it) and recorded as the one offer.
        guard interactor.claimRecoveryCheckOffer(for: candidate) else {
            return
        }
        var followUp: (() -> Void)?
        let locale = selectedLocale
        let viewModel = SheetAlertPresentableViewModel.protectedRecoveryCheckOffer(
            locale: locale,
            onCheck: { [weak self] in
                followUp = {
                    guard let self else { return }
                    self.router.showProtectedRecoveryCheck(wallet: candidate, locale: locale, from: self.view)
                }
            },
            onClose: {
                followUp?()
            }
        )
        router.present(viewModel: viewModel, from: view)
    }

    /// Funds at an old address the wallet left; its password-protected account stays because it
    /// holds funds too or could not be checked.
    func presentOldAddressArrivals(retriesLeft: Int) {
        // A retry scheduled earlier waits for Switch's outcome, which goes first.
        guard !isSwitchingNoPasswordAccounts, pendingSwitchOutcome == nil else {
            return
        }
        guard !pendingOldAddressArrivals.isEmpty else {
            presentRecoveryCheckOffer(retriesLeft: retriesLeft)
            return
        }
        guard
            let controller = view?.controller,
            controller.viewIfLoaded?.window != nil,
            controller.presentedViewController == nil
        else {
            guard retriesLeft > 0 else {
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + StoredRecordsNoticeConstants.retryDelay) { [weak self] in
                self?.presentOldAddressArrivals(retriesLeft: retriesLeft - 1)
            }
            return
        }

        let arrivals = pendingOldAddressArrivals
        pendingOldAddressArrivals = []
        let viewModel = UniversalWalletPasswordNotice.arrivals(arrivals, locale: selectedLocale) { [weak self] in
            guard let self else { return }
            self.interactor.acknowledgeOldAddressArrivals(arrivals)
            // A check while this was open may have queued the same arrivals again.
            let shown = Set(arrivals.map { "\($0.walletId ?? "")|\($0.notificationKey)" })
            self.pendingOldAddressArrivals.removeAll { shown.contains("\($0.walletId ?? "")|\($0.notificationKey)") }
            self.presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
        }
        router.present(viewModel: viewModel, from: view)
    }

    /// Only a notice the user closed counts as shown. One the lock screen closed, or one that
    /// could not be presented, stays pending for the next launch and releases the notices after it.
    func finishUpdateSecurityNotice(_ outcome: StartupNoticeOutcome) {
        if outcome == .closed {
            updateSecurityNotice.acknowledge()
            if operatingSystemSecurityNotice.isPending {
                presentOperatingSystemSecurityNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
                return
            }
        }
        isUpdateSecurityNoticeActive = false
        presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
    }

    /// Follows the update notice and, like it, counts as shown only once the user has closed it.
    func presentOperatingSystemSecurityNotice(retriesLeft: Int) {
        guard
            let controller = view?.controller,
            controller.viewIfLoaded?.window != nil,
            controller.presentedViewController == nil
        else {
            guard retriesLeft > 0 else {
                finishOperatingSystemSecurityNotice(.notPresented)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + StoredRecordsNoticeConstants.retryDelay) { [weak self] in
                self?.presentOperatingSystemSecurityNotice(retriesLeft: retriesLeft - 1)
            }
            return
        }

        let onClose: () -> Void = { [weak self] in
            self?.finishOperatingSystemSecurityNotice(.closed)
        }
        let viewModel = SheetAlertPresentableViewModel.operatingSystemSecurityNotice(
            locale: selectedLocale,
            onClose: onClose
        )

        router.presentNotice(
            viewModel: viewModel,
            onInterrupted: { [weak self] in self?.finishOperatingSystemSecurityNotice(.interrupted) },
            from: view
        )
    }

    func finishOperatingSystemSecurityNotice(_ outcome: StartupNoticeOutcome) {
        if outcome == .closed {
            operatingSystemSecurityNotice.acknowledge()
        }
        isUpdateSecurityNoticeActive = false
        presentNextStoredRecordsNotice(retriesLeft: StoredRecordsNoticeConstants.presentationRetries)
    }

    func storedRecordsNoticeContent(
        for notice: StoredWalletRecordsNotice,
        onAction: @escaping (@escaping () -> Void) -> Void
    ) -> StoredRecordsNoticeContent {
        let languages = selectedLocale.rLanguages

        switch notice {
        case let .recordsNotShown(wallets, chainAccounts):
            let importAction = SheetAlertPresentableAction(
                title: R.string.localizable.importWallet(preferredLanguages: languages),
                style: .pinkBackgroundWhiteText
            ) { [weak self] in
                onAction {
                    self?.router.showImportWallet(defaultSource: .mnemonic, from: self?.view)
                }
            }

            return StoredRecordsNoticeContent(
                title: R.string.localizable.walletRecordsSheetTitle(preferredLanguages: languages),
                message: StoredWalletRecordsNoticeText.explanation(
                    wallets: wallets, chainAccounts: chainAccounts, locale: selectedLocale
                ),
                actions: [importAction, SheetAlertPresentableAction(title: RecoveryText.string("export"), style: .pinkBackgroundWhiteText) { [weak self] in
                    onAction { RetainedDataRestoreRouter.shared.showEmergencyMaterial(from: self?.view) }
                }]
            )
        case let .storedChainAccounts(walletIds, walletNames):
            var actions: [SheetAlertPresentableAction] = []
            if walletIds.contains(wallet.metaId) {
                let detailsAction = SheetAlertPresentableAction(
                    title: R.string.localizable.walletChainAccountsNoticeAction(preferredLanguages: languages),
                    style: .pinkBackgroundWhiteText
                ) { [weak self] in
                    onAction {
                        guard let self else { return }
                        self.router.showWalletDetails(from: self.view, wallet: self.wallet)
                    }
                }
                actions.append(detailsAction)
            }

            return StoredRecordsNoticeContent(
                title: R.string.localizable.walletChainAccountsNoticeTitle(preferredLanguages: languages),
                message: R.string.localizable.walletChainAccountsNoticeMessage(
                    walletNames.joined(separator: ", "), preferredLanguages: languages
                ),
                actions: actions
            )
        }
    }
}

// MARK: - Localizable

extension WalletMainContainerPresenter: Localizable {
    func applyLocalization() {
        provideViewModel()
    }
}

extension WalletMainContainerPresenter: WalletMainContainerModuleInput {}

extension WalletMainContainerPresenter: WalletsManagmentModuleOutput {
    func showAddNewWallet() {
        router.showCreateNewWallet(from: view)
    }

    func showImportWallet(defaultSource: AccountImportSource) {
        router.showImportWallet(defaultSource: defaultSource, from: view)
    }

    func showImportGoogle() {
        router.showBackupSelectWallet(from: view)
    }

    func showGetPreinstalledWallet() {
        router.showGetPreinstalledWallet(from: view)
    }
}

// MARK: - ScanQRModuleOutput

extension WalletMainContainerPresenter: ScanQRModuleOutput {
    func didFinishWith(scanType: QRMatcherType) {
        switch scanType {
        case let .qrInfo(qrInfoType):
            do {
                // A link that can't be paid as it asks is refused before the send form opens.
                if case let .cex(info) = qrInfoType { _ = try TonPaymentLink(info.address) }
            } catch {
                router.present(error: error, from: view, locale: selectedLocale)
                return
            }
            router.showSendFlow(
                from: view,
                wallet: wallet,
                initialData: .init(qrInfoType: qrInfoType)
            )
        case let .walletConnect(uri):
            walletConnect(with: uri)
        }
    }
}
