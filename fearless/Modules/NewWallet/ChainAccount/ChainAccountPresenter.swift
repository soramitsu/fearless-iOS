import Foundation
import SoraFoundation
import BigInt
import SSFModels

final class ChainAccountPresenter {
    weak var view: ChainAccountViewProtocol?
    let wireframe: ChainAccountWireframeProtocol
    let interactor: ChainAccountInteractorInputProtocol
    let viewModelFactory: ChainAccountViewModelFactoryProtocol
    let logger: LoggerProtocol
    var chainAsset: ChainAsset {
        interactor.chainAsset
    }

    var mode: ChainAccountViewMode

    var wallet: MetaAccountModel
    weak var moduleOutput: ChainAccountModuleOutput?
    private let balanceInfoModule: BalanceInfoModuleInput

    private lazy var rampProvider = RampProvider()
    private lazy var moonpayProvider: PurchaseProviderProtocol = {
        let config: ApplicationConfigProtocol = ApplicationConfig.shared
        return MoonpayProviderFactory().createProvider(apiKey: config.moonPayApiKey)
    }()

    private var frozen: NoneStateOptional<Decimal?> = .none
    private var balanceLocks: NoneStateOptional<Decimal?> = .none
    private var balance: NoneStateOptional<WalletBalanceInfo?> = .none
    private var minimumBalance: NoneStateOptional<BigUInt?> = .none
    private var accountInfo: NoneStateOptional<AccountInfo?> = .none
    /// The providers the buy picker shows; a selection is resolved against these.
    private var presentedPurchaseActions: [PurchaseAction] = []
    private var contextId = UUID()
    private var displayedChainAssetId: ChainAssetId
    private let balanceViewModelFactory: BalanceViewModelFactoryProtocol

    init(
        interactor: ChainAccountInteractorInputProtocol,
        wireframe: ChainAccountWireframeProtocol,
        viewModelFactory: ChainAccountViewModelFactoryProtocol,
        logger: LoggerProtocol,
        wallet: MetaAccountModel,
        moduleOutput: ChainAccountModuleOutput?,
        balanceInfoModule: BalanceInfoModuleInput,
        localizationManager: LocalizationManagerProtocol,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        mode: ChainAccountViewMode
    ) {
        displayedChainAssetId = interactor.chainAsset.chainAssetId
        self.interactor = interactor
        self.wireframe = wireframe
        self.viewModelFactory = viewModelFactory
        self.logger = logger
        self.wallet = wallet
        self.moduleOutput = moduleOutput
        self.balanceInfoModule = balanceInfoModule
        self.balanceViewModelFactory = balanceViewModelFactory
        self.mode = mode
        self.localizationManager = localizationManager
    }

    private func provideViewModel() {
        let chainAccountViewModel = viewModelFactory.buildChainAccountViewModel(
            chainAsset: chainAsset,
            wallet: wallet,
            mode: mode
        )

        let contextId = contextId
        DispatchQueue.main.async { [weak self] in
            guard let self, self.contextId == contextId else { return }
            view?.didReceiveState(.loaded(chainAccountViewModel))
        }
    }

    private func provideBalanceViewModel() {
        guard
            case var .value(accountInfoValue) = accountInfo,
            case let .value(frozenValue) = frozen,
            case let .value(balanceLocksValue) = balanceLocks
        else {
            publishBalance(nil)
            return
        }

        let balanceValue: WalletBalanceInfo?
        if case let .value(value) = balance {
            balanceValue = value
        } else if UniversalWalletChainAccountSupport.isUniversalWalletChain(
            chainAsset.chain.chainId
        ) {
            balanceValue = nil
        } else {
            publishBalance(nil)
            return
        }

        if
            let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId,
            let optionalAccountInfo = balanceValue?.accountInfos[chainAsset.uniqueKey(accountId: accountId)],
            let wrappedAccountInfo = optionalAccountInfo {
            accountInfoValue = wrappedAccountInfo
        }

        let free = accountInfoValue?.data.sendAvailable ?? BigUInt.zero
        let registryPrice = balanceValue?.prices.first(where: { $0.priceId == chainAsset.asset.priceId })
            ?? chainAsset.asset.getPrice(for: wallet.selectedCurrency)
        // `untrustedAssets` withholds the registry price of a look-alike token,
        // whatever its shared price id is worth.
        let priceData = PortfolioUntrustedPriceList.bundled.contains(chainAsset) ? nil : registryPrice
        let freeBalance = Decimal.fromSubstrateAmount(
            free,
            precision: Int16(chainAsset.asset.precision)
        ) ?? Decimal.zero

        let transferrableBalance = max(.zero, freeBalance - frozenValue.or(.zero))
        let transferrableValue = balanceViewModelFactory.balanceFromPrice(transferrableBalance, priceData: priceData, usageCase: .detailsCrypto)

        let balanceViewModel: ChainAccountBalanceViewModel
        if UniversalWalletRegistry.bitcoinNetwork(for: chainAsset.chain.chainId) != nil {
            // Bitcoin has no locks. Its second row is what the wallet received or got back as
            // change that still waits for a block: counted in the total, not yet spendable.
            let pendingBalance = Decimal.fromSubstrateAmount(
                accountInfoValue?.data.frozen ?? .zero,
                precision: Int16(chainAsset.asset.precision)
            ) ?? Decimal.zero
            balanceViewModel = ChainAccountBalanceViewModel(
                transferrableValue: transferrableValue,
                lockedValue: balanceViewModelFactory.balanceFromPrice(
                    pendingBalance,
                    priceData: priceData,
                    usageCase: .detailsCrypto
                ),
                hasLockedTokens: false,
                lockedTitle: LocalizableResource { _ in
                    NSLocalizedString(
                        "bitcoin.balance.pending_confirmation",
                        value: "Pending confirmation",
                        comment: "Bitcoin received or returned as change, waiting for its first confirmation"
                    )
                }
            )
        } else {
            let totalLocked = balanceLocksValue.or(.zero) + frozenValue.or(.zero)
            let lockedValue = balanceViewModelFactory.balanceFromPrice(totalLocked, priceData: priceData, usageCase: .detailsCrypto)
            balanceViewModel = ChainAccountBalanceViewModel(
                transferrableValue: transferrableValue,
                lockedValue: lockedValue,
                hasLockedTokens: totalLocked > Decimal.zero
            )
        }

        publishBalance(balanceViewModel)
    }

    private func publishBalance(_ model: ChainAccountBalanceViewModel?) {
        let contextId = contextId
        DispatchQueue.main.async { [weak self] in
            guard let self, self.contextId == contextId else { return }
            view?.didReceive(balanceViewModel: model)
        }
    }

    private func resetBalanceContext() {
        contextId = UUID()
        presentedPurchaseActions = []
        accountInfo = .none
        frozen = .none
        balanceLocks = .none
        balance = .none
        minimumBalance = .none
        publishBalance(nil)
    }

    private func getPurchaseActions() -> [PurchaseAction] {
        var actions: [PurchaseAction] = []

        if let address = wallet.fetch(for: chainAsset.chain.accountRequest())?.toAddress() {
            let allAssets = Array(chainAsset.chain.assets)
            let chainAssetModel = allAssets.first(where: { $0.id == chainAsset.asset.id })

            var availableProviders: [PurchaseProviderProtocol] = []
            chainAssetModel?.purchaseProviders?.compactMap { $0 }.forEach {
                switch $0 {
                case .moonpay:
                    availableProviders.append(moonpayProvider)
                case .ramp:
                    availableProviders.append(rampProvider)
                }
            }

            let providersAggregator = PurchaseAggregator.defaultAggregator(
                with: availableProviders.isEmpty ? nil : availableProviders
            )
            actions = providersAggregator.buildPurchaseActions(asset: chainAsset.asset, address: address)
        }
        return actions
    }

    private func startReplaceAccountFlow() {
        let contextId = contextId
        func showCreateFlow() {
            let rLanguages = localizationManager?.selectedLocale.rLanguages
            let actionTitle = R.string.localizable.commonOk(preferredLanguages: rLanguages)
            let action = SheetAlertPresentableAction(title: actionTitle) { [weak self] in
                guard let self, self.contextId == contextId else { return }
                wireframe.showCreate(uniqueChainModel: model, from: view)
            }

            let title = R.string.localizable.commonNoScreenshotTitle(preferredLanguages: rLanguages)
            let message = R.string.localizable.commonNoScreenshotMessage(preferredLanguages: rLanguages)
            let viewModel = SheetAlertPresentableViewModel(
                title: title,
                message: message,
                actions: [action],
                closeAction: nil,
                icon: R.image.iconWarningBig()
            )

            wireframe.present(viewModel: viewModel, from: view)
        }

        let model = UniqueChainModel(meta: wallet, chain: chainAsset.chain)
        let options: [ReplaceChainOption] = ReplaceChainOption.allCases
        wireframe.showUniqueChainSourceSelection(
            from: view,
            items: options,
            callback: { [weak self] selectedIndex in
                guard let self, self.contextId == contextId, let option = options[safe: selectedIndex] else { return }
                switch option {
                case .create:
                    showCreateFlow()
                case .import:
                    wireframe.showImport(uniqueChainModel: model, from: view)
                }
            }
        )
    }
}

extension ChainAccountPresenter: ChainAccountModuleInput {}

extension ChainAccountPresenter: ChainAccountPresenterProtocol {
    func didPullToRefresh() {
        interactor.updateData()
    }

    func addressDidCopied() {
        wireframe.presentStatus(
            with: AddressCopiedEvent(locale: selectedLocale),
            animated: true
        )
    }

    func setup() {
        interactor.setup()
        provideViewModel()
    }

    func didTapBackButton() {
        wireframe.close(view: view)
    }

    func didTapSendButton() {
        guard !UniversalWalletChainAccountSupport.chainId(
            chainAsset.chain.chainId,
            matches: UniversalWalletRegistry.taira.chainId
        ), !UniversalWalletChainAccountSupport.chainId(
            chainAsset.chain.chainId,
            matches: UniversalWalletRegistry.nexus.chainId
        ) else {
            return
        }

        wireframe.presentSendFlow(
            from: view,
            chainAsset: chainAsset,
            wallet: wallet
        )
    }

    func didTapReceiveButton() {
        wireframe.presentReceiveFlow(
            from: view,
            asset: chainAsset.asset,
            chain: chainAsset.chain,
            wallet: wallet
        )
    }

    func didTapBuyButton() {
        let actions = getPurchaseActions()
        presentedPurchaseActions = actions
        wireframe.presentBuyFlow(
            from: view,
            items: actions,
            delegate: self
        )
    }

    func didTapCrossChainButton() {
        wireframe.presentCrossChainFlow(
            from: view,
            chainAsset: chainAsset,
            wallet: wallet
        )
    }

    func didTapOptionsButton() {
        guard let address = wallet.fetch(for: chainAsset.chain.accountRequest())?.toAddress() else {
            return
        }
        interactor.getAvailableExportOptions(for: address)
    }

    func didTapSelectNetwork() {
        let selectedChainId: ChainModel.Id? = mode == .simple ? nil : chainAsset.chain.chainId
        wireframe.showSelectNetwork(
            from: view,
            wallet: wallet,
            selectedChainId: selectedChainId,
            chainModels: interactor.availableChainAssets.map(\.chain).withoutDuplicates(),
            delegate: self
        )
    }

    func didTapPolkaswapButton() {
        wireframe.showPolkaswap(
            from: view,
            chainAsset: chainAsset,
            wallet: wallet
        )
    }

    func didTapLockedInfoButton() {
        wireframe.presentLockedInfo(
            from: view,
            chainAsset: chainAsset,
            wallet: wallet
        )
    }
}

extension ChainAccountPresenter: ChainAccountInteractorOutputProtocol {
    func didReceiveAssetFrozen(_ frozen: Decimal?) {
        self.frozen = .value(frozen)
        provideBalanceViewModel()
    }

    func didReceiveAssetFrozenError(_ error: Error) {
        frozen = .value(nil)
        provideBalanceViewModel()
        logger.customError(error)
    }

    func didReceiveExportOptions(options: [ExportOption]) {
        var items = Self.baseActions(for: chainAsset.chain)
        if interactor.checkIsClaimAvailable() { items.append(.claimCrowdloanRewards) }

        let contextId = contextId
        let selectionCallback: ModalPickerSelectionCallback = { [weak self] selectedIndex in
            guard let self, self.contextId == contextId, let action = items[safe: selectedIndex] else { return }
            switch action {
            case .export:
                guard let address =
                    self.wallet.fetch(for: self.chainAsset.chain.accountRequest())?.toAddress()
                else { return }
                self.wireframe.showExport(
                    for: address,
                    chain: self.chainAsset.chain,
                    options: options,
                    locale: self.selectedLocale,
                    wallet: self.wallet,
                    from: self.view
                )
            case .switchNode:
                self.wireframe.presentNodeSelection(
                    from: self.view,
                    chain: self.chainAsset.chain
                )
            case .replace:
                self.startReplaceAccountFlow()
            case .claimCrowdloanRewards:
                self.wireframe.showClaimCrowdloanRewardsFlow(
                    from: self.view,
                    chainAsset: self.chainAsset,
                    wallet: self.wallet
                )
            default:
                break
            }
        }

        wireframe.presentChainActionsFlow(
            from: view,
            items: items,
            chain: chainAsset.chain,
            callback: selectionCallback
        )
    }

    func didReceive(availableChainAssets: [ChainAsset]) {
        guard mode == .simple else {
            return
        }

        balanceInfoModule.replace(infoType: .chainAssets(chainAssets: availableChainAssets, wallet: wallet))
    }

    func didUpdate(chainAsset: ChainAsset) {
        if displayedChainAssetId != chainAsset.chainAssetId {
            displayedChainAssetId = chainAsset.chainAssetId
            resetBalanceContext()
        }
        provideViewModel()

        if mode == .extended {
            balanceInfoModule.replace(infoType: .chainAsset(
                wallet: wallet,
                chainAsset: chainAsset
            ))
        }

        moduleOutput?.updateTransactionHistory(for: chainAsset)
    }

    func didReceiveBalanceLocks(_ balanceLocks: Decimal?) {
        self.balanceLocks = .value(balanceLocks)
        provideBalanceViewModel()
    }

    func didReceiveBalanceLocksError(_ error: Error) {
        balanceLocks = .value(nil)
        provideBalanceViewModel()
        logger.error("Did receive balance locks error: \(error.logSafeDescription)")
    }

    func didReceiveWalletBalancesResult(_ result: WalletBalancesResult) {
        switch result {
        case let .success(balances):
            balance = .value(balances[wallet.metaId])
            provideBalanceViewModel()
        case let .failure(error):
            balance = .value(nil)
            provideBalanceViewModel()
            logger.error(error.localizedDescription)
        }
    }

    func didReceiveMinimumBalance(result: Result<BigUInt, Error>) {
        switch result {
        case let .success(minimumBalance):
            self.minimumBalance = .value(minimumBalance)
        case let .failure(error):
            minimumBalance = .value(nil)
            logger.error("Did receive minimum balance error: \(error.logSafeDescription)")
        }
    }

    func didReceive(accountInfo: AccountInfo?, for chainAsset: ChainAsset, accountId: AccountId) {
        guard chainAsset.chainAssetId == self.chainAsset.chainAssetId,
              wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId == accountId else { return }
        self.accountInfo = .value(accountInfo)
        if UniversalWalletChainAccountSupport.isUniversalWalletChain(
            chainAsset.chain.chainId
        ) {
            balanceInfoModule.replace(
                infoType: .chainAsset(wallet: wallet, chainAsset: chainAsset)
            )
        }
        provideBalanceViewModel()
    }

    func didReceiveWallet(wallet: MetaAccountModel) {
        let request = chainAsset.chain.accountRequest()
        let previousAccount = self.wallet.fetch(for: request)
        let currentAccount = wallet.fetch(for: request)
        let accountChanged = previousAccount?.accountId != currentAccount?.accountId
            || previousAccount?.publicKey != currentAccount?.publicKey
            || previousAccount?.cryptoType != currentAccount?.cryptoType
            || previousAccount?.isChainAccount != currentAccount?.isChainAccount
            || previousAccount?.legacyTonAddress != currentAccount?.legacyTonAddress
        if self.wallet.metaId != wallet.metaId || accountChanged { resetBalanceContext() }
        self.wallet = wallet
        provideViewModel()
    }
}

extension ChainAccountPresenter {
    static func baseActions(for chain: ChainModel) -> [ChainAction] {
        if UniversalWalletChainAccountSupport.isUniversalWalletChain(chain.chainId) {
            return []
        }

        var actions: [ChainAction] = [.export]
        if !chain.isEthereum {
            actions.append(.switchNode)
        }
        actions.append(.replace)
        return actions
    }
}

extension ChainAccountPresenter: Localizable {
    func applyLocalization() {
        provideViewModel()
    }
}

extension ChainAccountPresenter: ModalPickerViewControllerDelegate {
    func modalPickerDidSelectModelAtIndex(_ index: Int, context _: AnyObject?) {
        guard let action = presentedPurchaseActions[safe: index] else {
            return
        }
        wireframe.presentPurchaseWebView(from: view, action: action)
    }
}

extension ChainAccountPresenter: SelectNetworkDelegate {
    func chainSelection(
        view _: SelectNetworkViewInput,
        didCompleteWith chain: ChainModel?,
        contextTag _: Int?
    ) {
        guard let chain = chain else {
            return
        }

        switch mode {
        case .simple:
            let chainAsset = ChainAsset(chain: chain, asset: self.chainAsset.asset)
            wireframe.showDetails(from: view, chainAsset: chainAsset, wallet: wallet)
        case .extended:
            interactor.update(chain: chain)
        }
    }
}
