import Foundation
import SoraFoundation
import BigInt
import SSFModels

enum PolkaswapQuoteResponsePolicy {
    /// Shows a reply that answers the question on screen now, unless a newer reply to it is shown already.
    ///
    /// Every SORA block asks the same question again. Accepting only the newest request's reply (2026.11.5) threw
    /// away every reply that took longer than a block, so a slow round trip kept the quote off screen indefinitely.
    static func shouldAccept(
        response: PolkaswapQuoteParams,
        latest: PolkaswapQuoteParams?,
        lastAccepted: PolkaswapQuoteParams?,
        currentFromAssetId: String?,
        currentToAssetId: String?
    ) -> Bool {
        guard
            let latest,
            response.asksSameQuote(as: latest),
            response.fromAssetId == currentFromAssetId,
            response.toAssetId == currentToAssetId
        else {
            return false
        }

        guard let lastAccepted, lastAccepted.asksSameQuote(as: response) else {
            return true
        }

        return response.issueOrder > lastAccepted.issueOrder
    }
}

// swiftlint:disable file_length type_body_length
final class PolkaswapAdjustmentPresenter {
    private enum InputTag: Int {
        case swapFrom = 0
        case swapTo
    }

    private enum Constants {
        static let slippadgeTolerance: Float = 0.5
        /// Waits for typing to pause; the quote itself takes a few hundred milliseconds.
        static let quotesRequestDelay: CGFloat = 0.3
        /// A block refresh adds no request while a reply this recent is still awaited.
        static let quoteRefreshPatience: TimeInterval = 10
    }

    // MARK: Private properties

    private weak var view: PolkaswapAdjustmentViewInput?
    private weak var confirmationScreenModuleInput: PolkaswapSwapConfirmationModuleInput?
    private let router: PolkaswapAdjustmentRouterInput
    private let interactor: PolkaswapAdjustmentInteractorInput
    weak var bannersModuleInput: BannersModuleInput?

    private let wallet: MetaAccountModel
    private let viewModelFactory: PolkaswapAdjustmentViewModelFactoryProtocol
    private let dataValidatingFactory: SendDataValidatingFactory
    private let logger: LoggerProtocol

    private var polkaswapRemoteSettings: PolkaswapRemoteSettings?
    private let xorChainAsset: ChainAsset
    private var swapVariant: SwapVariant = .desiredInput
    private var swapFromChainAsset: ChainAsset?
    private var swapToChainAsset: ChainAsset?
    private var marketSource: SwapMarketSourceProtocol?
    private var polkaswapDexForRoute: PolkaswapDex?
    private var calcalatedAmounts: SwapQuoteAmounts?
    private var detailsViewModel: PolkaswapAdjustmentDetailsViewModel?
    private var quotesWorkItem: DispatchWorkItem?
    private var latestQuoteParams: PolkaswapQuoteParams?
    private var lastAcceptedQuoteParams: PolkaswapQuoteParams?
    private var quoteIssueOrder: UInt64 = 0
    private var awaitedQuoteSince: Date?

    private var slippadgeTolerance: Float = Constants.slippadgeTolerance
    private var selectedLiquiditySourceType: LiquiditySourceType {
        didSet {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.view?.didReceive(market: self.selectedLiquiditySourceType)
            }
        }
    }

    private var swapFromInputResult: AmountInputResult?
    private var swapFromBalance: Decimal?
    private var swapToInputResult: AmountInputResult?
    private var swapToBalance: Decimal?

    private var reportedFeeFailureDex: UInt32?
    private var networkFee: Decimal?
    private var networkFeeViewModel: BalanceViewModelProtocol?

    private var xorBalance: Decimal?
    private var xorBalanceMinusFee: Decimal {
        (xorBalance ?? 0) - (networkFee ?? 0)
    }

    private var loadingCollector = PolkaswapAdjustmentViewLoadingCollector()

    private var disclaimerWasShown = false

    // MARK: - Constructors

    init(
        wallet: MetaAccountModel,
        xorChainAsset: ChainAsset,
        swapChainAsset: ChainAsset?,
        viewModelFactory: PolkaswapAdjustmentViewModelFactoryProtocol,
        dataValidatingFactory: SendDataValidatingFactory,
        logger: LoggerProtocol = Logger.shared,
        interactor: PolkaswapAdjustmentInteractorInput,
        router: PolkaswapAdjustmentRouterInput,
        swapVariant: SwapVariant,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.wallet = wallet
        self.xorChainAsset = xorChainAsset
        self.viewModelFactory = viewModelFactory
        self.dataValidatingFactory = dataValidatingFactory
        self.logger = logger
        selectedLiquiditySourceType = LiquiditySourceType.smart
        self.interactor = interactor
        self.router = router
        self.swapVariant = swapVariant
        self.localizationManager = localizationManager

        switch swapVariant {
        case .desiredInput:
            swapFromChainAsset = swapChainAsset
        case .desiredOutput:
            swapToChainAsset = swapChainAsset
        }
    }

    // MARK: - Private methods

    private func runLoadingState() {
        guard swapFromInputResult != nil || swapToInputResult != nil else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.view?.setButtonLoadingState(isLoading: true)
        }
        loadingCollector.reset()
    }

    private func checkLoadingState() {
        if loadingCollector.isReady {
            DispatchQueue.main.async { [weak self] in
                self?.view?.setButtonLoadingState(isLoading: false)
            }
        }
    }

    private func provideFromAssetVewModel(updateAmountInput: Bool = true) {
        var balance: Decimal? = swapFromBalance
        if swapFromChainAsset == xorChainAsset, let xorBalance = xorBalance, let networkFee = networkFee {
            balance = xorBalance - networkFee
        }
        let inputAmount = swapFromInputResult?
            .absoluteValue(from: balance ?? .zero)
        let balanceViewModelFactory = buildBalanceSwapToViewModelFactory(
            wallet: wallet,
            for: swapFromChainAsset
        )

        let swapFromPrice = swapFromChainAsset?.asset.getPrice(for: wallet.selectedCurrency)

        let viewModel = balanceViewModelFactory?.createAssetBalanceViewModel(
            inputAmount,
            balance: swapFromBalance,
            priceData: swapFromPrice
        ).value(for: selectedLocale)

        let inputViewModel = balanceViewModelFactory?
            .createBalanceInputViewModel(inputAmount)
            .value(for: selectedLocale)

        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceiveSwapFrom(viewModel: viewModel)
            if updateAmountInput {
                self?.view?.didReceiveSwapFrom(amountInputViewModel: inputViewModel)
            }
        }

        loadingCollector.fromReady = true
        checkLoadingState()
    }

    private func provideToAssetVewModel(updateAmountInput: Bool = true) {
        let inputAmount = swapToInputResult?
            .absoluteValue(from: swapToBalance ?? .zero)
        let balanceViewModelFactory = buildBalanceSwapToViewModelFactory(
            wallet: wallet,
            for: swapToChainAsset
        )

        let swapToPrice = swapToChainAsset?.asset.getPrice(for: wallet.selectedCurrency)

        let viewModel = balanceViewModelFactory?.createAssetBalanceViewModel(
            inputAmount,
            balance: swapToBalance,
            priceData: swapToPrice
        ).value(for: selectedLocale)

        let inputViewModel = balanceViewModelFactory?
            .createBalanceInputViewModel(inputAmount)
            .value(for: selectedLocale)

        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceiveSwapTo(viewModel: viewModel)
            if updateAmountInput {
                self?.view?.didReceiveSwapTo(amountInputViewModel: inputViewModel)
            }
        }

        loadingCollector.toReady = true
        checkLoadingState()
    }

    private func buildBalanceSwapToViewModelFactory(
        wallet: MetaAccountModel,
        for chainAsset: ChainAsset?
    ) -> BalanceViewModelFactoryProtocol? {
        guard let chainAsset = chainAsset else {
            return nil
        }
        let assetInfo = chainAsset.asset
            .displayInfo(with: chainAsset.chain.icon)
        let balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: assetInfo,
            selectedMetaAccount: wallet
        )
        return balanceViewModelFactory
    }

    /// A changed pair, amount, direction or market: the shown quote no longer applies, so ask again.
    private func fetchQuotes() {
        quotesWorkItem?.cancel()
        quotesWorkItem = nil
        latestQuoteParams = nil
        reportedFeeFailureDex = nil
        awaitedQuoteSince = nil
        invalidateCalculatedQuote()

        guard let quoteParams = makeCurrentQuoteParams() else {
            return
        }
        latestQuoteParams = quoteParams

        let task = DispatchWorkItem { [weak self] in
            self?.sendQuoteRequest(quoteParams)
        }
        quotesWorkItem = task
        DispatchQueue.main.asyncAfter(deadline: .now() + Constants.quotesRequestDelay, execute: task)
    }

    /// A new SORA block may move prices. Ask the same question again, but keep the shown quote and any request
    /// already on its way: cancelling them on every block is what kept quotes from ever arriving.
    private func refreshQuotesForNewBlock() {
        guard quotesWorkItem == nil else {
            // The user is still typing; that request is about to go out.
            return
        }

        if let awaitedQuoteSince, Date().timeIntervalSince(awaitedQuoteSince) < Constants.quoteRefreshPatience {
            return
        }

        guard let quoteParams = makeCurrentQuoteParams() else {
            return
        }

        if let latestQuoteParams, !latestQuoteParams.asksSameQuote(as: quoteParams) {
            // The inputs changed without passing through fetchQuotes(); treat it as a new question.
            fetchQuotes()
            return
        }

        latestQuoteParams = quoteParams
        sendQuoteRequest(quoteParams)
    }

    private func sendQuoteRequest(_ quoteParams: PolkaswapQuoteParams) {
        quotesWorkItem = nil
        awaitedQuoteSince = Date()
        interactor.fetchQuotes(with: quoteParams)
    }

    private func makeCurrentQuoteParams() -> PolkaswapQuoteParams? {
        guard let swapFromChainAsset = swapFromChainAsset,
              let swapToChainAsset = swapToChainAsset,
              let marketSourcer = marketSource
        else {
            return nil
        }

        guard
            let swapFromAssetId = swapFromChainAsset.asset.currencyId,
            let swapToAssetId = swapToChainAsset.asset.currencyId
        else {
            return nil
        }

        let amount: String
        if swapVariant == .desiredInput {
            var balance: Decimal? = swapFromBalance
            if swapFromChainAsset == xorChainAsset {
                balance = xorBalanceMinusFee
            }
            guard let fromAmountDecimal = swapFromInputResult?.absoluteValue(from: balance ?? .zero) else {
                return nil
            }
            let bigUIntValue = fromAmountDecimal.toSubstrateAmount(
                precision: Int16(swapFromChainAsset.asset.precision)
            ) ?? .zero
            amount = String(bigUIntValue)
        } else {
            guard let toAmountDecimal = swapToInputResult?.absoluteValue(from: swapToBalance ?? .zero) else {
                return nil
            }
            let bigUIntValue = toAmountDecimal.toSubstrateAmount(
                precision: Int16(swapToChainAsset.asset.precision)
            ) ?? .zero
            amount = String(bigUIntValue)
        }

        quoteIssueOrder &+= 1

        return PolkaswapQuoteParams(
            issueOrder: quoteIssueOrder,
            fromAssetId: swapFromAssetId,
            toAssetId: swapToAssetId,
            amount: amount,
            swapVariant: swapVariant,
            liquiditySources: marketSourcer.getRemoteMarketSources(),
            filterMode: selectedLiquiditySourceType.filterMode
        )
    }

    private func subscribeToPoolUpdates() {
        interactor.subscribeOnBlocks()
    }

    private func activateCurrentPair() {
        guard let polkaswapRemoteSettings,
              let swapFromChainAsset,
              let swapToChainAsset
        else {
            return
        }

        marketSource = SwapMarketSource(
            fromAssetId: swapFromChainAsset.asset.currencyId,
            toAssetId: swapToChainAsset.asset.currencyId,
            remoteSettings: polkaswapRemoteSettings
        )
        interactor.didReceive(swapFromChainAsset, swapToChainAsset)
        subscribeToPoolUpdates()
        fetchQuotes()

        interactor.estimateFee(
            dexId: "0",
            fromAssetId: swapFromChainAsset.asset.currencyId ?? "",
            toAssetId: swapToChainAsset.asset.currencyId ?? "",
            swapVariant: swapVariant,
            swapAmount: SwapAmount(type: swapVariant, desired: .zero, slip: .zero),
            filter: selectedLiquiditySourceType.filterMode,
            liquiditySourceType: selectedLiquiditySourceType
        )
    }

    private func provideAmount(
        params: PolkaswapQuoteParams,
        quotes: [SwapValues]
    ) {
        guard let amounts = viewModelFactory.createAmounts(
            fromAsset: swapFromChainAsset?.asset,
            toAsset: swapToChainAsset?.asset,
            params: params,
            quote: quotes,
            swapVariant: swapVariant
        ), let dex = polkaswapRemoteSettings?.availableDexIds.first(where: {
            $0.code == amounts.bestQuote.dexId
        }) else {
            if calcalatedAmounts == nil {
                invalidateParams()
                showIssue(.quote)
            }
            return
        }

        setAndDisplayAmount(amounts: amounts)
        calcalatedAmounts = amounts
        polkaswapDexForRoute = dex
        fetchSwapFee(amounts: amounts)

        detailsViewModel = provideDetailsViewModel(with: amounts)

        guard let params = preparePreviewParams() else {
            return
        }
        confirmationScreenModuleInput?.updateModule(with: params)
    }

    private func provideDetailsViewModel(
        with amounts: SwapQuoteAmounts
    ) -> PolkaswapAdjustmentDetailsViewModel? {
        guard let swapToChainAsset = swapToChainAsset,
              let swapFromChainAsset = swapFromChainAsset,
              let polkaswapRemoteSettings = polkaswapRemoteSettings
        else {
            return nil
        }
        let detailsViewModel = viewModelFactory.createDetailsViewModel(
            with: amounts,
            swapToChainAsset: swapToChainAsset,
            swapFromChainAsset: swapFromChainAsset,
            swapVariant: swapVariant,
            availableDexIds: polkaswapRemoteSettings.availableDexIds,
            slippadgeTolerance: slippadgeTolerance,
            locale: selectedLocale
        )

        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceiveDetails(viewModel: detailsViewModel)
        }

        loadingCollector.detailsReady = true
        checkLoadingState()

        return detailsViewModel
    }

    private func setAndDisplayAmount(amounts: SwapQuoteAmounts) {
        switch swapVariant {
        case .desiredInput:
            swapToInputResult = .absolute(amounts.toAmount)
            provideToAssetVewModel()
        case .desiredOutput:
            swapFromInputResult = .absolute(amounts.toAmount)
            provideFromAssetVewModel()
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.view?.didReceive(variant: self.swapVariant)
        }
    }

    private func fetchSwapFee(amounts: SwapQuoteAmounts) {
        guard let polkaswapRemoteSettings = polkaswapRemoteSettings else {
            return
        }
        let fromAssetId = swapFromChainAsset?.asset.currencyId ?? polkaswapRemoteSettings.xstusdId
        let toAssetId = swapToChainAsset?.asset.currencyId ?? polkaswapRemoteSettings.xstusdId
        let desiredAsset = swapVariant == .desiredInput ? swapFromChainAsset : swapToChainAsset
        let quotedAsset = swapVariant == .desiredInput ? swapToChainAsset : swapFromChainAsset
        let desired = amounts.fromAmount
            .toSubstrateAmount(precision: Int16(desiredAsset?.asset.precision ?? 18)) ?? .zero
        let slippage = (Decimal(string: String(slippadgeTolerance)) ?? .zero) / 100
        let limit = amounts.toAmount * (swapVariant == .desiredInput ? 1 - slippage : 1 + slippage)
        let slip = limit.toSubstrateAmount(precision: Int16(quotedAsset?.asset.precision ?? 18)) ?? .zero
        invalidateFee()
        let swapAmount = SwapAmount(
            type: swapVariant,
            desired: desired,
            slip: slip
        )

        interactor.estimateFee(
            dexId: "\(amounts.bestQuote.dexId ?? 0)",
            fromAssetId: fromAssetId,
            toAssetId: toAssetId,
            swapVariant: swapVariant,
            swapAmount: swapAmount,
            filter: selectedLiquiditySourceType.filterMode,
            liquiditySourceType: selectedLiquiditySourceType
        )
    }

    private func invalidateFee() {
        networkFee = nil
        networkFeeViewModel = nil
        loadingCollector.feeReady = false
        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceiveNetworkFee(fee: nil)
        }
    }

    private func showIssue(_ issue: PolkaswapDiagnostic.Issue, dex: UInt32? = nil) {
        let diagnostic = PolkaswapDiagnostic(issue, dex: dex)
        logger.error(diagnostic.code)
        // A background update must not cover a confirmation or its pending-transaction receipt.
        guard confirmationScreenModuleInput == nil else { return }
        DispatchQueue.main.async { [weak self] in
            self?.view?.setButtonLoadingState(isLoading: false)
        }
        let content = diagnostic.toErrorContent(for: selectedLocale)
        router.present(message: content.message, title: content.title, closeAction: nil, from: view)
    }

    private func feeFailed(_ issue: PolkaswapDiagnostic.Issue = .fee) {
        invalidateFee()
        // Startup probes and block refreshes can run repeatedly with no user-entered amount.
        guard calcalatedAmounts != nil, let dex = polkaswapDexForRoute?.code else { return }
        guard reportedFeeFailureDex != dex else {
            view?.setButtonLoadingState(isLoading: false)
            return
        }
        reportedFeeFailureDex = dex
        showIssue(issue, dex: dex)
    }

    private func provideFeeViewModel() {
        guard let swapFromFee = networkFee else {
            return
        }
        let balanceViewModelFactory = viewModelFactory
            .createBalanceViewModelFactory(for: xorChainAsset)
        let feeViewModel = balanceViewModelFactory.balanceFromPrice(
            swapFromFee,
            priceData: xorChainAsset.asset.getPrice(for: wallet.selectedCurrency),
            isApproximately: true,
            usageCase: .detailsCrypto
        ).value(for: selectedLocale)
        DispatchQueue.main.async {
            self.view?.didReceiveNetworkFee(fee: feeViewModel)
        }
        networkFeeViewModel = feeViewModel

        loadingCollector.feeReady = true
        checkLoadingState()
    }

    private func invalidateParams() {
        quotesWorkItem?.cancel()
        quotesWorkItem = nil
        latestQuoteParams = nil
        reportedFeeFailureDex = nil
        awaitedQuoteSince = nil
        invalidateCalculatedQuote()
        calcalatedAmounts = nil
        swapFromInputResult = nil
        swapToInputResult = nil
        provideFromAssetVewModel()
        provideToAssetVewModel()

        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceiveDetails(viewModel: nil)
        }
    }

    private func invalidateCalculatedQuote() {
        calcalatedAmounts = nil
        polkaswapDexForRoute = nil
        detailsViewModel = nil

        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceiveDetails(viewModel: nil)
        }
    }

    private func preparePreviewParams() -> PolkaswapPreviewParams? {
        var swapFromBalance = swapFromBalance
        if swapFromChainAsset == xorChainAsset {
            swapFromBalance = xorBalanceMinusFee
        }
        guard let swapFromChainAsset = swapFromChainAsset,
              let swapToChainAsset = swapToChainAsset,
              let polkaswapDexForRoute = polkaswapDexForRoute,
              let networkFeeViewModel = networkFeeViewModel,
              let detailsViewModel = detailsViewModel,
              let fromAmount = swapFromInputResult?.absoluteValue(from: swapFromBalance ?? .zero),
              let toAmount = swapToInputResult?.absoluteValue(from: swapToBalance ?? .zero)
        else {
            return nil
        }

        let params = PolkaswapPreviewParams(
            wallet: wallet,
            soraChinAsset: xorChainAsset,
            swapFromChainAsset: swapFromChainAsset,
            swapToChainAsset: swapToChainAsset,
            fromAmount: fromAmount,
            toAmount: toAmount,
            slippadgeTolerance: slippadgeTolerance,
            swapVariant: swapVariant,
            market: selectedLiquiditySourceType,
            polkaswapDexForRoute: polkaswapDexForRoute,
            networkFee: networkFeeViewModel,
            detailsViewModel: detailsViewModel,
            minMaxValue: detailsViewModel.minMaxReceiveValue
        )
        return params
    }

    private func showMarketSelectionAlert() {
        let chooseAssetTitle = R.string.localizable
            .polkaswapMarketAlertChooseAction(preferredLanguages: selectedLocale.rLanguages)
        let chooseAssetAction = SheetAlertPresentableAction(
            title: chooseAssetTitle,
            button: UIFactory.default.createMainActionButton()
        ) { [weak self] in
            guard let strongSelf = self else { return }
            var contextTag: Int?
            var filterChainAsset: ChainAsset?
            if let swapFromChainAsset = strongSelf.swapFromChainAsset {
                filterChainAsset = swapFromChainAsset
                contextTag = InputTag.swapTo.rawValue
            } else if let swapToChainAsset = strongSelf.swapToChainAsset {
                contextTag = InputTag.swapFrom.rawValue
                filterChainAsset = swapToChainAsset
            }
            let showChainAssets = strongSelf.xorChainAsset.chain.chainAssets
                .filter { $0.chainAssetId != filterChainAsset?.chainAssetId }
            strongSelf.router.showSelectAsset(
                from: strongSelf.view,
                wallet: strongSelf.wallet,
                chainAssets: showChainAssets,
                selectedAssetId: strongSelf.swapFromChainAsset?.asset.id,
                contextTag: contextTag,
                output: strongSelf
            )
        }
        let closeTitle = R.string.localizable
            .commonCancel(preferredLanguages: selectedLocale.rLanguages)

        let alertTitle = R.string.localizable
            .polkaswapMarketAlertTitle(preferredLanguages: selectedLocale.rLanguages)
        let alertMessage = R.string.localizable
            .polkaswapMarketAlertMessage(preferredLanguages: selectedLocale.rLanguages)
        let viewModel = SheetAlertPresentableViewModel(
            title: alertTitle,
            message: alertMessage,
            actions: [chooseAssetAction],
            closeAction: closeTitle,
            dismissCompletion: nil,
            icon: R.image.iconWarningBig()
        )
        router.present(
            viewModel: viewModel,
            from: view
        )
    }

    private func runCanXorPayValidation(sendAmount: Decimal) {
        DataValidationRunner(validators: [
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: xorBalance),
                feeAndTip: networkFee ?? .zero,
                sendAmount: sendAmount,
                locale: selectedLocale
            )
        ]).runValidation {}
    }

    private func presentAddMoreAmountAlert() {
        let message = R.string.localizable
            .polkaswapAddMoreAmountMessage(preferredLanguages: selectedLocale.rLanguages)
        router.present(
            message: message + "\n\n" + PolkaswapDiagnostic(.xor, dex: polkaswapDexForRoute?.code).code,
            title: "",
            closeAction: nil,
            from: view
        )
    }

    func toggleSwapDirection() {
        if swapVariant == .desiredInput {
            swapVariant = .desiredOutput
        } else {
            swapVariant = .desiredInput
        }
    }
}

// MARK: - PolkaswapAdjustmentViewOutput

extension PolkaswapAdjustmentPresenter: PolkaswapAdjustmentViewOutput {
    func viewDidAppear() {
        interactor.fetchDisclaimerVisible()

        #if F_RELEASE
            bannersModuleInput?.update(banners: [.liquidityPools])
        #else
            bannersModuleInput?.update(banners: [.liquidityPools, .liquidityPoolsTest])
        #endif
    }

    func didLoad(view: PolkaswapAdjustmentViewInput) {
        self.view = view
        interactor.setup(with: self)
        interactor.didReceive(swapFromChainAsset, swapToChainAsset)
        fetchSwapFee(amounts: .mockQuoteAmount)
        view.didReceive(market: selectedLiquiditySourceType)
    }

    func didTapBackButton() {
        router.dismiss(view: view)
    }

    func didTapMarketButton() {
        guard let marketSourcer = marketSource else {
            showMarketSelectionAlert()
            return
        }
        let markets = marketSourcer.getMarketSources()
        router.showSelectMarket(
            from: view,
            markets: markets,
            selectedMarket: selectedLiquiditySourceType,
            slippadgeTolerance: slippadgeTolerance,
            moduleOutput: self
        )
    }

    func didTapSelectFromAsset() {
        let showChainAssets = xorChainAsset.chain.chainAssets
            .filter { $0.chainAssetId != swapToChainAsset?.chainAssetId }
        router.showSelectAsset(
            from: view,
            wallet: wallet,
            chainAssets: showChainAssets,
            selectedAssetId: swapFromChainAsset?.asset.id,
            contextTag: InputTag.swapFrom.rawValue,
            output: self
        )
    }

    func didTapSelectToAsset() {
        let showChainAssets = xorChainAsset.chain.chainAssets
            .filter { $0.chainAssetId != swapFromChainAsset?.chainAssetId }
        router.showSelectAsset(
            from: view,
            wallet: wallet,
            chainAssets: showChainAssets,
            selectedAssetId: swapToChainAsset?.asset.id,
            contextTag: InputTag.swapTo.rawValue,
            output: self
        )
    }

    func selectFromAmountPercentage(_ percentage: Float) {
        runLoadingState()

        swapVariant = .desiredInput
        swapFromInputResult = .rate(Decimal(Double(percentage)))
        provideFromAssetVewModel()
        fetchQuotes()

        if swapFromChainAsset == xorChainAsset {
            let inputAmount = swapFromInputResult?
                .absoluteValue(from: xorBalanceMinusFee)
            runCanXorPayValidation(sendAmount: inputAmount ?? .zero)
        }
    }

    func updateFromAmount(_ newValue: Decimal) {
        runLoadingState()

        swapVariant = .desiredInput
        swapFromInputResult = .absolute(newValue)
        provideFromAssetVewModel(updateAmountInput: false)
        fetchQuotes()
    }

    func selectToAmountPercentage(_ percentage: Float) {
        runLoadingState()

        swapVariant = .desiredOutput
        swapToInputResult = .rate(Decimal(Double(percentage)))
        provideToAssetVewModel()
        fetchQuotes()
    }

    func updateToAmount(_ newValue: Decimal) {
        runLoadingState()

        swapVariant = .desiredOutput
        swapToInputResult = .absolute(newValue)
        provideToAssetVewModel(updateAmountInput: false)
        fetchQuotes()
    }

    func didTapSwitchInputsButton() {
        runLoadingState()

        let fromChainAsset = swapFromChainAsset
        let toChainAsset = swapToChainAsset
        swapToChainAsset = fromChainAsset
        swapFromChainAsset = toChainAsset

        let fromInput = swapFromInputResult
        let toInput = swapToInputResult
        swapToInputResult = fromInput
        swapFromInputResult = toInput

        let fromBalance = swapFromBalance
        let toBalance = swapToBalance
        swapToBalance = fromBalance
        swapFromBalance = toBalance

        toggleSwapDirection()
        provideFromAssetVewModel()
        provideToAssetVewModel()
        activateCurrentPair()
    }

    func didTapMinReceiveInfo() {
        var infoText: String
        var infoTitle: String
        switch swapVariant {
        case .desiredInput:
            infoTitle = R.string.localizable
                .polkaswapMinReceived(preferredLanguages: selectedLocale.rLanguages)
            infoText = R.string.localizable
                .polkaswapMinimumReceivedInfo(preferredLanguages: selectedLocale.rLanguages)
        case .desiredOutput:
            infoTitle = R.string.localizable
                .polkaswapMaxReceived(preferredLanguages: selectedLocale.rLanguages)
            infoText = R.string.localizable
                .polkaswapMaximumSoldInfo(preferredLanguages: selectedLocale.rLanguages)
        }
        router.presentInfo(
            message: infoText,
            title: infoTitle,
            from: view
        )
    }

    func didTapNetworkFeeInfo() {
        let infoTitle = R.string.localizable
            .commonNetworkFee(preferredLanguages: selectedLocale.rLanguages)
        let infoText = R.string.localizable
            .polkaswapNetworkFeeInfo(preferredLanguages: selectedLocale.rLanguages)
        router.presentInfo(
            message: infoText,
            title: infoTitle,
            from: view
        )
    }

    func didTapPreviewButton() {
        guard confirmationScreenModuleInput == nil else {
            return
        }
        guard MultiChainFeaturePolicy.current.polkaswapMutationsEnabled else {
            let disabled = PolkaswapDiagnostic(.disabled, dex: polkaswapDexForRoute?.code)
                .toErrorContent(for: selectedLocale)
            router.presentInfo(message: disabled.message, title: disabled.title, from: view)
            return
        }

        if reportedFeeFailureDex != nil, let amounts = calcalatedAmounts {
            // An explicit retry refreshes only the estimate. It cannot submit the swap.
            reportedFeeFailureDex = nil
            view?.setButtonLoadingState(isLoading: true)
            fetchSwapFee(amounts: amounts)
            return
        }
        guard let networkFee = networkFee,
              let params = preparePreviewParams(),
              let amounts = calcalatedAmounts
        else {
            return
        }

        validatePreview(params, amounts: amounts, networkFee: networkFee)
    }

    private func validatePreview(
        _ params: PolkaswapPreviewParams,
        amounts: SwapQuoteAmounts,
        networkFee: Decimal
    ) {
        let dex = params.polkaswapDexForRoute.code
        guard let xorBalance, let swapFromBalance else {
            showIssue(.balanceRead, dex: dex)
            return
        }

        // An XOR output can cover the fee. Count only the guaranteed amount from this quote,
        // without writing a hypothetical credit back to the account's balance.
        let outputIsXor = params.swapToChainAsset.identifier == xorChainAsset.identifier
        let boundedOutput = swapVariant == .desiredInput ? params.minMaxValue : params.toAmount
        let feeBalance = xorBalance + (outputIsXor ? boundedOutput : .zero)
        guard feeBalance >= networkFee else {
            if outputIsXor {
                presentAddMoreAmountAlert()
            } else {
                showIssue(.xor, dex: dex)
            }
            return
        }

        let sendAmount = swapVariant == .desiredInput ? amounts.fromAmount : params.minMaxValue
        let feeAndTip = params.swapFromChainAsset.identifier == xorChainAsset.identifier ? networkFee : .zero
        guard swapFromBalance >= sendAmount + feeAndTip else {
            showIssue(swapFromBalance < sendAmount ? .balance : .xor, dex: dex)
            return
        }

        DataValidationRunner(validators: [
            dataValidatingFactory.has(fee: networkFee, locale: selectedLocale, onError: { [weak self] in
                self?.fetchSwapFee(amounts: amounts)
            }),
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: feeBalance),
                feeAndTip: networkFee,
                sendAmount: .zero,
                locale: selectedLocale
            ),
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: swapFromBalance),
                feeAndTip: feeAndTip,
                sendAmount: sendAmount,
                locale: selectedLocale
            )
        ]).runValidation { [weak self] in
            self?.confirmationScreenModuleInput = self?.router.showConfirmation(with: params, from: self?.view, completeClosure: {
                self?.invalidateParams()
            })
        }
    }

    func didTapInput(variant: SwapVariant) {
        guard swapVariant != variant else {
            return
        }
        swapVariant = variant
        runLoadingState()
        provideFromAssetVewModel()
        provideToAssetVewModel()
        fetchQuotes()
    }
}

// MARK: - PolkaswapAdjustmentInteractorOutput

extension PolkaswapAdjustmentPresenter: PolkaswapAdjustmentInteractorOutput {
    func didReceive(error _: Error) {
        // Individual exchanges can fail while another one still provides a valid route.
        logger.error(PolkaswapDiagnostic(.network).code)
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset) {
        switch result {
        case let .success(accountInfo):
            if swapFromChainAsset == chainAsset {
                swapFromBalance = accountInfo.map {
                    Decimal.fromSubstrateAmount(
                        $0.data.sendAvailable,
                        precision: Int16(chainAsset.asset.precision)
                    )
                } ?? .zero
                provideFromAssetVewModel()
            }
            if swapToChainAsset == chainAsset {
                swapToBalance = accountInfo.map {
                    Decimal.fromSubstrateAmount(
                        $0.data.sendAvailable,
                        precision: Int16(chainAsset.asset.precision)
                    )
                } ?? .zero
                provideToAssetVewModel()
            }
            if xorChainAsset == chainAsset {
                xorBalance = accountInfo.map {
                    Decimal.fromSubstrateAmount(
                        $0.data.sendAvailable,
                        precision: Int16(chainAsset.asset.precision)
                    )
                } ?? .zero
            }
        case .failure:
            guard swapFromChainAsset == chainAsset || swapToChainAsset == chainAsset ||
                xorChainAsset == chainAsset else {
                return
            }
            if swapFromChainAsset == chainAsset { swapFromBalance = nil }
            if swapToChainAsset == chainAsset { swapToBalance = nil }
            if xorChainAsset == chainAsset { xorBalance = nil }
            let diagnostic = PolkaswapDiagnostic(.balanceRead, dex: polkaswapDexForRoute?.code)
            if confirmationScreenModuleInput == nil {
                router.present(error: diagnostic, from: view, locale: selectedLocale)
            }
        }

        fetchQuotes()
    }

    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        switch result {
        case let .success(info):
            guard let feeValue = BigUInt(info.fee),
                  let fee = Decimal.fromSubstrateAmount(
                      feeValue,
                      precision: Int16(xorChainAsset.asset.precision)
                  )
            else {
                feeFailed()
                return
            }

            reportedFeeFailureDex = nil
            networkFee = fee
            provideFeeViewModel()
            if swapFromChainAsset == xorChainAsset, swapVariant == .desiredInput,
               case .rate? = swapFromInputResult,
               let amounts = calcalatedAmounts,
               swapFromInputResult?.absoluteValue(from: xorBalanceMinusFee) != amounts.fromAmount {
                runLoadingState()
                provideFromAssetVewModel()
                fetchQuotes()
                return
            }
            if let params = preparePreviewParams() {
                confirmationScreenModuleInput?.updateModule(with: params)
            }
        case let .failure(error):
            feeFailed(PolkaswapDiagnostic.estimateIssue(error))
        }
    }

    func didReceiveDex(infos: [PolkaswapDexInfo], fromAssetId: String, toAssetId: String) {
        let availableDexsInfos = infos
            .filter { $0.pathIsAvailable }
            .sorted(by: { $0.markets.count > $1.markets.count })

        guard fromAssetId == swapFromChainAsset?.asset.currencyId,
              toAssetId == swapToChainAsset?.asset.currencyId,
              let marketSourcer = marketSource
        else {
            return
        }

        let alertTitle = R.string.localizable
            .polkaswapDexAlertTitle(preferredLanguages: selectedLocale.rLanguages)
        let alertMessage = R.string.localizable
            .polkaswapDexAlertMessage(preferredLanguages: selectedLocale.rLanguages)

        guard let dexInfo = availableDexsInfos.first else {
            invalidateCalculatedQuote()
            guard infos.isNotEmpty else {
                showIssue(.network)
                return
            }
            DispatchQueue.main.async {
                self.router.present(
                    message: alertMessage + "\n\n" + PolkaswapDiagnostic(.quote).code,
                    title: alertTitle,
                    closeAction: nil,
                    from: self.view
                )
            }
            return
        }

        let sourcesLiquidity = dexInfo.markets.map { LiquiditySourceType(rawValue: $0) }
        let addedSources = polkaswapRemoteSettings?.availableSources.filter {
            sourcesLiquidity.contains($0)
        }

        marketSourcer.didLoad(addedSources ?? [])
    }

    func didReceiveSwapValues(_ valuesMap: [SwapValues], params: PolkaswapQuoteParams, errors _: [Error]) {
        if let latestQuoteParams, params.issueOrder >= latestQuoteParams.issueOrder {
            awaitedQuoteSince = nil
        }

        guard PolkaswapQuoteResponsePolicy.shouldAccept(
            response: params,
            latest: latestQuoteParams,
            lastAccepted: lastAcceptedQuoteParams,
            currentFromAssetId: swapFromChainAsset?.asset.currencyId,
            currentToAssetId: swapToChainAsset?.asset.currencyId
        ) else {
            return
        }

        guard valuesMap.isNotEmpty else {
            // A failed block refresh keeps the quote on screen. Only a missing initial quote needs a sheet.
            if calcalatedAmounts == nil, params.amount != "0" {
                invalidateParams()
                showIssue(.quote)
            }
            return
        }

        lastAcceptedQuoteParams = params
        provideAmount(params: params, quotes: valuesMap)
    }

    func didReceiveSettings(settings: PolkaswapRemoteSettings?) {
        let previousSettings = polkaswapRemoteSettings
        polkaswapRemoteSettings = settings

        guard let settings else {
            marketSource = nil
            invalidateParams()
            invalidateFee()
            showIssue(.network)
            return
        }
        guard settings != previousSettings else {
            return
        }

        fetchSwapFee(amounts: .mockQuoteAmount)
        activateCurrentPair()
    }

    func updateQuotes() {
        refreshQuotesForNewBlock()
    }

    func didReceiveDisclaimer(isRead: Bool) {
        guard !isRead, !disclaimerWasShown else {
            return
        }
        disclaimerWasShown = true
        router.showDisclaimer(moduleOutput: nil, from: view)
    }
}

// MARK: - Localizable

extension PolkaswapAdjustmentPresenter: Localizable {
    func applyLocalization() {}
}

extension PolkaswapAdjustmentPresenter: PolkaswapAdjustmentModuleInput {}

// MARK: - SelectAssetModuleOutput

extension PolkaswapAdjustmentPresenter: SelectAssetModuleOutput {
    func assetSelection(
        didCompleteWith chainAsset: ChainAsset?,
        contextTag: Int?
    ) {
        view?.didUpdating()
        guard let rawValue = contextTag,
              let input = InputTag(rawValue: rawValue),
              let chainAsset = chainAsset
        else {
            return
        }

        switch input {
        case .swapFrom:
            swapFromChainAsset = chainAsset
            provideFromAssetVewModel()
        case .swapTo:
            swapToChainAsset = chainAsset
            provideToAssetVewModel()
        }

        runLoadingState()
        activateCurrentPair()
    }
}

// MARK: - PolkaswapTransaktionSettingsModuleOutput

extension PolkaswapAdjustmentPresenter: PolkaswapTransaktionSettingsModuleOutput {
    func didReceive(market: LiquiditySourceType, slippadgeTolerance: Float) {
        guard slippadgeTolerance.isFinite, (0 ... 100).contains(slippadgeTolerance),
              selectedLiquiditySourceType != market || self.slippadgeTolerance != slippadgeTolerance else {
            return
        }
        reportedFeeFailureDex = nil
        loadingCollector.detailsReady = false

        DispatchQueue.main.async { [weak self] in
            self?.view?.setButtonLoadingState(isLoading: true)
        }

        if selectedLiquiditySourceType != market {
            selectedLiquiditySourceType = market
            subscribeToPoolUpdates()
            fetchQuotes()
        }
        if slippadgeTolerance != self.slippadgeTolerance {
            self.slippadgeTolerance = slippadgeTolerance
            guard let calcalatedAmounts = calcalatedAmounts else {
                return
            }
            fetchSwapFee(amounts: calcalatedAmounts)
            detailsViewModel = provideDetailsViewModel(with: calcalatedAmounts)
        }
    }
}

// MARK: - BannersModuleOutput

extension PolkaswapAdjustmentPresenter: BannersModuleOutput {
    func reloadBannersView() {}

    func didTapCloseBanners() {
        DispatchQueue.main.async { [weak self] in
            self?.view?.hideBanners()
        }
    }
}
