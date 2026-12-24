import Foundation
import SoraFoundation
import SSFPools
import BigInt
import SSFModels
import SSFPolkaswap

struct RemoveLiquidityLoadingCollector {
    var totalIssuanceReady: Bool
    var reservesReady: Bool
    var feeReady: Bool

    init() {
        totalIssuanceReady = false
        reservesReady = false
        feeReady = false
    }

    var isReady: Bool {
        totalIssuanceReady && reservesReady && feeReady
    }
}

protocol LiquidityPoolRemoveLiquidityConfirmViewInput: ControllerBackedProtocol {
    func didReceiveNetworkFee(fee: BalanceViewModelProtocol?)
    func setButtonLoadingState(isLoading: Bool)
    func didReceiveConfirmViewModel(_ viewModel: LiquidityPoolSupplyConfirmViewModel?)
}

protocol LiquidityPoolRemoveLiquidityViewInput: ControllerBackedProtocol {
    func didReceiveXorBalanceViewModel(balanceViewModel: BalanceViewModelProtocol?)
    func didReceiveSwapFrom(viewModel: AssetBalanceViewModelProtocol?)
    func didReceiveSwapTo(viewModel: AssetBalanceViewModelProtocol?)
    func didReceiveSwapFrom(amountInputViewModel: IAmountInputViewModel?)
    func didReceiveSwapTo(amountInputViewModel: IAmountInputViewModel?)
    func didReceiveSwapQuoteReady()
    func didReceiveNetworkFee(fee: BalanceViewModelProtocol?)
    func setButtonLoadingState(isLoading: Bool)
}

protocol LiquidityPoolRemoveLiquidityInteractorInput: AnyObject {
    func setup(with output: LiquidityPoolRemoveLiquidityInteractorOutput)
    func estimateFee(removeLiquidityInfo: RemoveLiquidityInfo)
    func cancelFeeEstimate()
    func submit(removeLiquidityInfo: RemoveLiquidityInfo)
}

final class LiquidityPoolRemoveLiquidityPresenter {
    // MARK: Private properties

    private weak var confirmView: LiquidityPoolRemoveLiquidityConfirmViewInput?
    private weak var setupView: LiquidityPoolRemoveLiquidityViewInput?

    private let router: LiquidityPoolRemoveLiquidityRouterInput
    private let interactor: LiquidityPoolRemoveLiquidityInteractorInput
    private let logger: LoggerProtocol
    private let chain: ChainModel
    private let wallet: MetaAccountModel
    private let liquidityPair: LiquidityPair
    private let dataValidatingFactory: SendDataValidatingFactory
    private let confirmViewModelFactory: LiquidityPoolSupplyConfirmViewModelFactory?
    private let submissionAuthorizer: SubmissionAuthorizing
    private var didSubmitTransactionClosure: (String) -> Void

    private enum AmountSource {
        case base, target, pool
    }

    private var amountSource = AmountSource.base
    private var removeInfo: RemoveLiquidityInfo?
    private var reserves: PolkaswapPoolReservesInfo?
    private let swapFromChainAsset: ChainAsset?
    private let swapToChainAsset: ChainAsset?
    private var baseAssetInputResult: AmountInputResult?
    private var baseAssetBalance: Decimal?
    private var targetAssetInputResult: AmountInputResult?
    private var targetAssetBalance: Decimal?
    private var accountPoolInfo: AccountPool?
    private var totalIssuance: BigUInt?
    private var reservesValue: BigUInt?

    private var networkFeeViewModel: BalanceViewModelProtocol?
    private var networkFee: Decimal?
    private var xorBalance: Decimal?
    private var xorBalanceMinusFee: Decimal {
        (xorBalance ?? 0) - (networkFee ?? 0)
    }

    private var baseTargetRate: Decimal?
    private var dexId: String?

    private var loadingCollector = RemoveLiquidityLoadingCollector()
    private let feeRetry = LiquidityFeeRetry()
    /// False while there is no amount, or when the fee cannot be estimated until the user changes something.
    private var isFeeExpected = true
    private var feeError: ReviewedPolkaswapPoolSubmissionError?

    private var baseAssetResultAmount: Decimal? {
        guard let baseAssetInputResult else {
            return nil
        }

        return baseAssetInputResult.absoluteValue(from: accountPoolInfo?.baseAssetPooled ?? .zero)
    }

    private var targetAssetResultAmount: Decimal? {
        guard let targetAssetInputResult else {
            return nil
        }

        return targetAssetInputResult.absoluteValue(from: accountPoolInfo?.targetAssetPooled ?? .zero)
    }

    // MARK: - Constructors

    init(
        interactor: LiquidityPoolRemoveLiquidityInteractorInput,
        router: LiquidityPoolRemoveLiquidityRouterInput,
        localizationManager: LocalizationManagerProtocol,
        wallet: MetaAccountModel,
        logger: LoggerProtocol,
        chain: ChainModel,
        liquidityPair: LiquidityPair,
        dataValidatingFactory: SendDataValidatingFactory,
        confirmViewModelFactory: LiquidityPoolSupplyConfirmViewModelFactory?,
        removeInfo: RemoveLiquidityInfo?,
        didSubmitTransactionClosure: @escaping (String) -> Void,
        submissionAuthorizer: SubmissionAuthorizing = SubmissionAuthorizer()
    ) {
        self.submissionAuthorizer = submissionAuthorizer
        self.interactor = interactor
        self.router = router
        self.wallet = wallet
        self.logger = logger
        self.chain = chain
        self.liquidityPair = liquidityPair
        self.dataValidatingFactory = dataValidatingFactory
        self.confirmViewModelFactory = confirmViewModelFactory
        self.removeInfo = removeInfo
        dexId = liquidityPair.dexId
        // Known before anything loads: a balance that arrives before the screen appears belongs to one of them.
        swapFromChainAsset = chain.chainAssets.first(where: { $0.asset.currencyId == liquidityPair.baseAssetId })
        swapToChainAsset = chain.chainAssets.first(where: { $0.asset.currencyId == liquidityPair.targetAssetId })
        self.didSubmitTransactionClosure = didSubmitTransactionClosure

        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func buildCallParameters() -> RemoveLiquidityInfo? {
        let chainAssets = Array(chain.assets)
        guard
            let dexId,
            let baseAsset = chainAssets.first(where: { $0.currencyId == liquidityPair.baseAssetId }),
            let targetAsset = chainAssets.first(where: { $0.currencyId == liquidityPair.targetAssetId }),
            let totalIssuance, totalIssuance > 0,
            let reserves = reservesValue, reserves > 0,
            self.reserves?.reserves.fee ?? 0 > 0,
            let baseAssetReserves = Decimal.fromSubstrateAmount(reserves, precision: Int16(baseAsset.precision)),
            let totalIssuanceDecimal = Decimal.fromSubstrateAmount(totalIssuance, precision: Int16(baseAsset.precision))
        else {
            return nil
        }

        let baseAssetInfo = PooledAssetInfo(id: liquidityPair.baseAssetId, precision: Int16(baseAsset.precision))
        let targetAssetInfo = PooledAssetInfo(id: liquidityPair.targetAssetId, precision: Int16(targetAsset.precision))

        let baseAssetAmount = baseAssetResultAmount ?? .zero
        let targetAssetAmount = targetAssetResultAmount ?? .zero
        guard baseAssetAmount >= 0, targetAssetAmount >= 0 else {
            return nil
        }

        let info = RemoveLiquidityInfo(
            dexId: dexId,
            baseAsset: baseAssetInfo,
            targetAsset: targetAssetInfo,
            baseAssetAmount: baseAssetAmount,
            targetAssetAmount: targetAssetAmount,
            baseAssetReserves: baseAssetReserves,
            totalIssuances: totalIssuanceDecimal,
            slippage: 0.5
        )

        return info
    }

    private func refreshFee() {
        feeRetry.cancel()
        interactor.cancelFeeEstimate()
        isFeeExpected = true
        feeError = nil
        networkFee = nil
        loadingCollector.feeReady = false
        provideFeeViewModel()
        guard removeInfo != nil || (baseAssetResultAmount ?? .zero > 0 && targetAssetResultAmount ?? .zero > 0) else {
            stopWaitingForFee()
            return
        }
        guard let info = removeInfo ?? buildCallParameters() else {
            return
        }

        interactor.estimateFee(removeLiquidityInfo: info)
    }

    private func checkLoadingState() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let isLoading = self.isFeeExpected && !self.loadingCollector.isReady
            self.setupView?.setButtonLoadingState(isLoading: isLoading)
            self.confirmView?.setButtonLoadingState(isLoading: isLoading)
        }
    }

    private func runLoadingState() {
        DispatchQueue.main.async { [weak self] in
            self?.setupView?.setButtonLoadingState(isLoading: true)
            self?.confirmView?.setButtonLoadingState(isLoading: true)
        }
    }

    private func resetLoadingState() {
        DispatchQueue.main.async { [weak self] in
            self?.setupView?.setButtonLoadingState(isLoading: false)
            self?.confirmView?.setButtonLoadingState(isLoading: false)
        }
    }

    private func provideFeeViewModel() {
        guard let swapFromFee = networkFee, let xorChainAsset = chain.utilityChainAssets().first else {
            networkFeeViewModel = nil
            DispatchQueue.main.async { [weak self] in
                self?.setupView?.didReceiveNetworkFee(fee: nil)
                self?.confirmView?.didReceiveNetworkFee(fee: nil)
            }
            checkLoadingState()
            return
        }
        let balanceViewModelFactory = createBalanceViewModelFactory(for: xorChainAsset)
        let feeViewModel = balanceViewModelFactory.balanceFromPrice(
            swapFromFee,
            priceData: xorChainAsset.asset.getPrice(for: wallet.selectedCurrency),
            isApproximately: true,
            usageCase: .detailsCrypto
        ).value(for: selectedLocale)

        DispatchQueue.main.async {
            self.setupView?.didReceiveNetworkFee(fee: feeViewModel)
            self.confirmView?.didReceiveNetworkFee(fee: feeViewModel)
        }

        networkFeeViewModel = feeViewModel

        checkLoadingState()
    }

    private func createBalanceViewModelFactory(for chainAsset: ChainAsset) -> BalanceViewModelFactory {
        let assetInfo = chainAsset.asset.displayInfo(with: chainAsset.chain.icon)
        let balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: assetInfo,
            selectedMetaAccount: wallet
        )
        return balanceViewModelFactory
    }

    private func provideFromAssetVewModel(updateAmountInput: Bool = true) {
        let balanceViewModelFactory = buildBalanceSwapToViewModelFactory(
            wallet: wallet,
            for: swapFromChainAsset
        )

        let swapFromPrice = swapFromChainAsset?.asset.getPrice(for: wallet.selectedCurrency)

        let viewModel = balanceViewModelFactory?.createAssetBalanceViewModel(
            baseAssetResultAmount,
            balance: accountPoolInfo?.baseAssetPooled,
            priceData: swapFromPrice
        ).value(for: selectedLocale)

        let inputViewModel = balanceViewModelFactory?
            .createBalanceInputViewModel(baseAssetResultAmount)
            .value(for: selectedLocale)

        DispatchQueue.main.async { [weak self] in
            self?.setupView?.didReceiveSwapFrom(viewModel: viewModel)

            if updateAmountInput {
                self?.setupView?.didReceiveSwapFrom(amountInputViewModel: inputViewModel)
            }
        }

        checkLoadingState()
    }

    private func provideToAssetVewModel(updateAmountInput: Bool = true) {
        let balanceViewModelFactory = buildBalanceSwapToViewModelFactory(
            wallet: wallet,
            for: swapToChainAsset
        )

        let swapToPrice = swapToChainAsset?.asset.getPrice(for: wallet.selectedCurrency)

        let viewModel = balanceViewModelFactory?.createAssetBalanceViewModel(
            targetAssetResultAmount,
            balance: accountPoolInfo?.targetAssetPooled,
            priceData: swapToPrice
        ).value(for: selectedLocale)

        let inputViewModel = balanceViewModelFactory?
            .createBalanceInputViewModel(targetAssetResultAmount)
            .value(for: selectedLocale)

        DispatchQueue.main.async { [weak self] in
            self?.setupView?.didReceiveSwapTo(viewModel: viewModel)

            if updateAmountInput {
                self?.setupView?.didReceiveSwapTo(amountInputViewModel: inputViewModel)
            }
        }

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

    private func provideConfirmViewModel() {
        guard let removeInfo else {
            return
        }
        let viewModel = confirmViewModelFactory?.buildViewModel(
            baseAssetAmount: removeInfo.baseAssetAmount,
            targetAssetAmount: removeInfo.targetAssetAmount,
            liquidityPair: liquidityPair,
            chain: chain,
            locale: selectedLocale
        )

        DispatchQueue.main.async { [weak self] in
            self?.confirmView?.didReceiveConfirmViewModel(viewModel)
        }
    }

    private func provideXorBalanceViewModel() {
        guard let xorBalance else {
            DispatchQueue.main.async { [weak self] in
                self?.setupView?.didReceiveXorBalanceViewModel(balanceViewModel: nil)
            }
            return
        }

        let balanceViewModelFactory = buildBalanceSwapToViewModelFactory(
            wallet: wallet,
            for: chain.utilityChainAssets().first
        )

        let xorPrice = chain.utilityAssets().first?.getPrice(for: wallet.selectedCurrency)

        let viewModel = balanceViewModelFactory?.balanceFromPrice(
            xorBalance,
            priceData: xorPrice,
            usageCase: .detailsCrypto
        ).value(for: selectedLocale)

        DispatchQueue.main.async { [weak self] in
            self?.setupView?.didReceiveXorBalanceViewModel(balanceViewModel: viewModel)
        }
    }

    private func handleRemovePool() {
        amountSource = .pool
        baseAssetInputResult = .absolute((accountPoolInfo?.baseAssetPooled).or(0))
        targetAssetInputResult = .absolute((accountPoolInfo?.targetAssetPooled).or(0))
        provideFromAssetVewModel()
        provideToAssetVewModel()

        refreshFee()
    }

    private func recalculateTargetAssetAmount(baseAssetAmount: Decimal?) {
        guard
            let baseAssetAmount,
            let baseAsset = swapFromChainAsset,
            let targetAsset = swapToChainAsset,
            let baseAssetPooled = (reserves?.reserves.reserves),
            let targetAssetPooled = reserves?.reserves.fee,
            let baseAssetPooledDecimal = Decimal.fromSubstrateAmount(baseAssetPooled, precision: Int16(baseAsset.asset.precision)),
            let targetAssetPooledDecimal = Decimal.fromSubstrateAmount(targetAssetPooled, precision: Int16(targetAsset.asset.precision)),
            baseAssetPooledDecimal > 0
        else {
            targetAssetInputResult = nil
            return
        }

        targetAssetInputResult = .absolute(baseAssetAmount * targetAssetPooledDecimal / baseAssetPooledDecimal)
    }

    private func recalculateBaseAssetAmount(targetAssetAmount: Decimal?) {
        guard
            let targetAssetAmount,
            let baseAsset = swapFromChainAsset,
            let targetAsset = swapToChainAsset,
            let baseAssetPooled = (reserves?.reserves.reserves),
            let targetAssetPooled = reserves?.reserves.fee,
            let baseAssetPooledDecimal = Decimal.fromSubstrateAmount(baseAssetPooled, precision: Int16(baseAsset.asset.precision)),
            let targetAssetPooledDecimal = Decimal.fromSubstrateAmount(targetAssetPooled, precision: Int16(targetAsset.asset.precision)),
            targetAssetPooledDecimal > 0
        else {
            baseAssetInputResult = nil
            return
        }

        baseAssetInputResult = .absolute(targetAssetAmount * baseAssetPooledDecimal / targetAssetPooledDecimal)
    }

    private func refreshAmounts() {
        switch amountSource {
        case .base:
            recalculateTargetAssetAmount(baseAssetAmount: baseAssetResultAmount)
        case .target:
            recalculateBaseAssetAmount(targetAssetAmount: targetAssetResultAmount)
        case .pool:
            baseAssetInputResult = .absolute(accountPoolInfo?.baseAssetPooled ?? 0)
            targetAssetInputResult = .absolute(accountPoolInfo?.targetAssetPooled ?? 0)
        }
        provideFromAssetVewModel()
        provideToAssetVewModel()
        refreshFee()
    }

    private func handleBaseAssetAmountChanged(updateAmountInput: Bool) {
        amountSource = .base
        let baseAssetAbsoluteValue = baseAssetResultAmount
        recalculateTargetAssetAmount(baseAssetAmount: baseAssetAbsoluteValue)

        provideFromAssetVewModel(updateAmountInput: updateAmountInput)
        provideToAssetVewModel()

        refreshFee()
    }

    private func handleTargetAssetAmountChanged(updateAmountInput: Bool) {
        amountSource = .target
        let targetAssetAbsoluteValue = targetAssetResultAmount
        recalculateBaseAssetAmount(targetAssetAmount: targetAssetAbsoluteValue)

        provideFromAssetVewModel()
        provideToAssetVewModel(updateAmountInput: updateAmountInput)

        refreshFee()
    }
}

// MARK: - Missing fee

private extension LiquidityPoolRemoveLiquidityPresenter {
    func stopWaitingForFee() {
        isFeeExpected = false
        DispatchQueue.main.async { [weak self] in
            self?.setupView?.didReceiveNetworkFee(fee: BalanceViewModel.noFee)
        }
        checkLoadingState()
    }

    /// Tells why there is no fee, which is also why the action cannot go on.
    func presentFeeError() -> Bool {
        guard let feeError, feeError != .insufficientPosition else { return false }
        router.presentInfo(
            message: feeError.message(for: selectedLocale),
            title: R.string.localizable.commonErrorGeneralTitle(preferredLanguages: selectedLocale.rLanguages),
            from: setupView
        )
        return true
    }
}

// MARK: - LiquidityPoolRemoveLiquidityConfirmViewOutput

extension LiquidityPoolRemoveLiquidityPresenter: LiquidityPoolRemoveLiquidityConfirmViewOutput {
    func didLoad(view: LiquidityPoolRemoveLiquidityConfirmViewInput) {
        confirmView = view
        interactor.setup(with: self)
        provideConfirmViewModel()
        refreshFee()
    }

    func didTapConfirmButton() {
        guard MultiChainFeaturePolicy.current.polkaswapMutationsEnabled else {
            router.presentInfo(
                message: "Liquidity actions are temporarily disabled by the remote safety switch.",
                title: "Liquidity actions paused",
                from: confirmView
            )
            return
        }
        guard ReviewedLiquidityPoolExecutionAuthority.allowsSubmission(remoteEnabled: true) else {
            router.presentInfo(
                message: ReviewedLiquidityPoolExecutionAuthority.unavailableReason,
                title: "Liquidity actions unavailable",
                from: confirmView
            )
            return
        }
        guard let removeInfo else {
            return
        }
        submissionAuthorizer.performAuthorized(from: confirmView) { [weak self] in
            self?.runLoadingState()
            self?.interactor.submit(removeLiquidityInfo: removeInfo)
        }
    }

    func didTapFeeInfo() {
        let view = setupView ?? confirmView
        router.presentInfo(
            message: R.string.localizable.lpNetworkFeeAlertText(preferredLanguages: selectedLocale.rLanguages),
            title: R.string.localizable.lpNetworkFeeAlertTitle(preferredLanguages: selectedLocale.rLanguages),
            from: view
        )
    }
}

// MARK: - LiquidityPoolRemoveLiquidityViewOutput

extension LiquidityPoolRemoveLiquidityPresenter: LiquidityPoolRemoveLiquidityViewOutput {
    func handleViewAppeared() {
        DispatchQueue.main.async {
            self.setupView?.didReceiveNetworkFee(fee: nil)
            self.confirmView?.didReceiveNetworkFee(fee: nil)
        }

        provideToAssetVewModel()
        provideFromAssetVewModel()
        refreshFee()
        checkLoadingState()
    }

    func didLoad(view: LiquidityPoolRemoveLiquidityViewInput) {
        setupView = view
        interactor.setup(with: self)

        refreshFee()
    }

    func didTapBackButton() {
        if let setupView {
            router.dismiss(view: setupView)
        } else if let confirmView {
            router.dismiss(view: confirmView)
        }
    }

    func didTapApyInfo() {
        var infoText: String
        var infoTitle: String
        infoTitle = R.string.localizable.lpApyAlertTitle(preferredLanguages: selectedLocale.rLanguages)
        infoText = R.string.localizable.lpApyAlertText(preferredLanguages: selectedLocale.rLanguages)
        router.presentInfo(
            message: infoText,
            title: infoTitle,
            from: setupView
        )
    }

    func didTapPreviewButton() {
        guard let info = buildCallParameters(), info.baseAssetAmount > 0, info.targetAssetAmount > 0 else {
            return
        }
        guard !presentFeeError() else { return }

        // No fee can be estimated for more than the position holds, so that comes first.
        let validators = [
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: accountPoolInfo?.baseAssetPooled),
                feeAndTip: .zero,
                sendAmount: baseAssetResultAmount,
                locale: selectedLocale
            ),
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: accountPoolInfo?.targetAssetPooled),
                feeAndTip: .zero,
                sendAmount: targetAssetResultAmount,
                locale: selectedLocale
            ),
            dataValidatingFactory.has(
                fee: networkFee,
                locale: selectedLocale,
                onError: { [weak self] in
                    self?.refreshFee()
                }
            ),
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: xorBalance),
                feeAndTip: networkFee,
                sendAmount: .zero,
                locale: selectedLocale
            )
        ]

        DataValidationRunner(validators: validators).runValidation { [weak self] in
            guard let self else {
                return
            }

            self.router.showConfirmation(
                chain: self.chain,
                wallet: self.wallet,
                liquidityPair: self.liquidityPair,
                info: info,
                didSubmitTransactionClosure: self.didSubmitTransactionClosure,
                from: self.setupView
            )
        }
    }

    func selectFromAmountPercentage(_ percentage: Float) {
        if percentage == 1.0 {
            handleRemovePool()
            return
        }

        runLoadingState()
        baseAssetInputResult = .rate(Decimal(Double(percentage)))
        handleBaseAssetAmountChanged(updateAmountInput: true)
    }

    func updateFromAmount(_ newValue: Decimal) {
        runLoadingState()
        baseAssetInputResult = .absolute(newValue)
        handleBaseAssetAmountChanged(updateAmountInput: false)
    }

    func selectToAmountPercentage(_ percentage: Float) {
        if percentage == 1.0 {
            handleRemovePool()
            return
        }

        runLoadingState()

        targetAssetInputResult = .rate(Decimal(Double(percentage)))
        handleTargetAssetAmountChanged(updateAmountInput: true)
    }

    func updateToAmount(_ newValue: Decimal) {
        runLoadingState()

        targetAssetInputResult = .absolute(newValue)
        handleTargetAssetAmountChanged(updateAmountInput: false)
    }
}

// MARK: - LiquidityPoolRemoveLiquidityInteractorOutput

extension LiquidityPoolRemoveLiquidityPresenter: LiquidityPoolRemoveLiquidityInteractorOutput {
    func didReceiveTransactionHash(_ hash: String) {
        guard let utilityChainAsset = chain.utilityChainAssets().first else {
            return
        }

        didSubmitTransactionClosure(hash)
        resetLoadingState()

        router.complete(on: confirmView, title: hash, chainAsset: utilityChainAsset)
    }

    func didReceiveSubmitError(error: Error) {
        resetLoadingState()
        // The submission comes from the confirmation, whose presenter has no setup view.
        let view: ControllerBackedProtocol? = confirmView ?? setupView
        if router.presentPendingSend(error, from: view, locale: selectedLocale) {
            return
        }
        router.present(error: error, from: view, locale: selectedLocale)
    }

    func didReceiveTotalIssuance(totalIssuance: BigUInt?) {
        self.totalIssuance = totalIssuance
        refreshFee()
        loadingCollector.totalIssuanceReady = true
        checkLoadingState()
    }

    func didReceiveTotalIssuanceError(error: Error) {
        logger.customError(error)
        didReceiveTotalIssuance(totalIssuance: nil)
    }

    func didReceiveUserPool(pool: AccountPool?) {
        accountPoolInfo = pool
        refreshAmounts()
    }

    func didReceiveFee(_ fee: BigUInt) {
        feeRetry.cancel()
        guard let utilityAsset = chain.utilityAssets().first else {
            return
        }

        networkFee = Decimal.fromSubstrateAmount(fee, precision: Int16(utilityAsset.precision))
        provideFeeViewModel()
        loadingCollector.feeReady = true
        checkLoadingState()
    }

    func didReceiveFeeError(_ error: Error) {
        logger.customError(error)
        networkFee = nil
        loadingCollector.feeReady = false
        if setupView != nil, let reason = error as? ReviewedPolkaswapPoolSubmissionError, !reason.isTemporary {
            feeError = reason
            stopWaitingForFee()
            return
        }
        provideFeeViewModel()
        feeRetry.schedule { [weak self] in self?.refreshFee() }
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset) {
        switch result {
        case let .success(accountInfo):
            if swapFromChainAsset == chainAsset {
                baseAssetBalance = accountInfo.map {
                    Decimal.fromSubstrateAmount(
                        $0.data.sendAvailable,
                        precision: Int16(chainAsset.asset.precision)
                    )
                } ?? .zero
                provideFromAssetVewModel()
            }
            if swapToChainAsset == chainAsset {
                targetAssetBalance = accountInfo.map {
                    Decimal.fromSubstrateAmount(
                        $0.data.sendAvailable,
                        precision: Int16(chainAsset.asset.precision)
                    )
                } ?? .zero
                provideToAssetVewModel()
            }
            if chain.utilityChainAssets().first == chainAsset {
                xorBalance = accountInfo.map {
                    Decimal.fromSubstrateAmount(
                        $0.data.sendAvailable,
                        precision: Int16(chainAsset.asset.precision)
                    )
                } ?? .zero

                provideXorBalanceViewModel()
            }
        case let .failure(error):
            logger.customError(error)
            if swapFromChainAsset == chainAsset {
                baseAssetBalance = nil
            }
            if swapToChainAsset == chainAsset {
                targetAssetBalance = nil
            }
            if chain.utilityChainAssets().first == chainAsset {
                xorBalance = nil
                provideXorBalanceViewModel()
            }
        }
    }

    func didReceivePoolReserves(reserves: PolkaswapPoolReservesInfo?) {
        self.reserves = reserves
        reservesValue = reserves?.reserves.reserves
        refreshAmounts()
        loadingCollector.reservesReady = true
        checkLoadingState()

        DispatchQueue.main.async { [weak self] in
            self?.setupView?.didReceiveSwapQuoteReady()
        }
    }

    func didReceiveUserPoolError(error: Error) {
        logger.customError(error)
        didReceiveUserPool(pool: nil)
    }

    func didReceivePoolReservesError(error: Error) {
        logger.customError(error)
        didReceivePoolReserves(reserves: nil)
    }
}

// MARK: - Localizable

extension LiquidityPoolRemoveLiquidityPresenter: Localizable {
    func applyLocalization() {}
}

extension LiquidityPoolRemoveLiquidityPresenter: LiquidityPoolRemoveLiquidityModuleInput {}
