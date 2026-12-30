import Foundation
import SoraFoundation
import SSFPools
import SSFPolkaswap
import SSFModels
import BigInt

struct SupplyLiquidityConfirmLoadingCollector {
    var feeReady: Bool

    init() {
        feeReady = false
    }

    var isReady: Bool {
        feeReady
    }
}

protocol LiquidityPoolSupplyConfirmViewInput: ControllerBackedProtocol {
    func didReceiveNetworkFee(fee: BalanceViewModelProtocol?)
    func setButtonLoadingState(isLoading: Bool)
    func didReceiveViewModel(_ viewModel: LiquidityPoolSupplyViewModel)
    func didReceiveConfirmationViewModel(_ viewModel: LiquidityPoolSupplyConfirmViewModel?)
}

protocol LiquidityPoolSupplyConfirmInteractorInput: AnyObject {
    func setup(with output: LiquidityPoolSupplyConfirmInteractorOutput)
    func estimateFee(supplyLiquidityInfo: SupplyLiquidityInfo)
    func submit(supplyLiquidityInfo: SupplyLiquidityInfo)
}

final class LiquidityPoolSupplyConfirmPresenter {
    // MARK: Private properties

    private weak var view: LiquidityPoolSupplyConfirmViewInput?
    private let router: LiquidityPoolSupplyConfirmRouterInput
    private let interactor: LiquidityPoolSupplyConfirmInteractorInput
    private let dataValidatingFactory: SendDataValidatingFactory
    private let logger: LoggerProtocol
    private let liquidityPair: LiquidityPair
    private let chain: ChainModel
    private let inputData: LiquidityPoolSupplyConfirmInputData
    private let viewModelFactory: LiquidityPoolSupplyConfirmViewModelFactory
    private let submissionAuthorizer: SubmissionAuthorizing
    private var didSubmitTransactionClosure: (String) -> Void

    private var apyInfo: PoolApyInfo?
    private let wallet: MetaAccountModel
    private let swapFromChainAsset: ChainAsset?
    private let swapToChainAsset: ChainAsset?
    private var networkFeeViewModel: BalanceViewModelProtocol?
    private var networkFee: Decimal?
    private var xorBalance: Decimal?
    private var xorBalanceMinusFee: Decimal {
        (xorBalance ?? 0) - (networkFee ?? 0)
    }

    private var availablePairs: [LiquidityPair]?

    private var swapFromBalance: Decimal?
    private var swapToBalance: Decimal?

    private var dexId: String?

    private enum SubmissionState { case idle, authorizing, submitting, completed }
    private var submissionState: SubmissionState = .idle
    private var reviewId = UUID()
    private var loadingCollector = SupplyLiquidityConfirmLoadingCollector()
    private let feeRetry = LiquidityFeeRetry()

    // MARK: - Constructors

    init(
        interactor: LiquidityPoolSupplyConfirmInteractorInput,
        router: LiquidityPoolSupplyConfirmRouterInput,
        localizationManager: LocalizationManagerProtocol,
        dataValidatingFactory: SendDataValidatingFactory,
        logger: LoggerProtocol,
        liquidityPair: LiquidityPair,
        chain: ChainModel,
        inputData: LiquidityPoolSupplyConfirmInputData,
        wallet: MetaAccountModel,
        viewModelFactory: LiquidityPoolSupplyConfirmViewModelFactory,
        didSubmitTransactionClosure: @escaping (String) -> Void,
        submissionAuthorizer: SubmissionAuthorizing = SubmissionAuthorizer()
    ) {
        self.submissionAuthorizer = submissionAuthorizer
        self.interactor = interactor
        self.router = router
        self.dataValidatingFactory = dataValidatingFactory
        self.logger = logger
        self.liquidityPair = liquidityPair
        swapFromChainAsset = chain.chainAssets.first(where: { $0.asset.currencyId == liquidityPair.baseAssetId })
        swapToChainAsset = chain.chainAssets.first(where: { $0.asset.currencyId == liquidityPair.targetAssetId })
        self.chain = chain
        self.inputData = inputData
        self.wallet = wallet
        self.viewModelFactory = viewModelFactory
        dexId = liquidityPair.dexId
        availablePairs = inputData.availablePools
        self.didSubmitTransactionClosure = didSubmitTransactionClosure

        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func refreshFee() {
        feeRetry.cancel()
        reviewId = UUID()
        if submissionState == .authorizing { submissionState = .idle }
        networkFee = nil
        loadingCollector.feeReady = false
        provideFeeViewModel()
        checkLoadingState()
        let chainAssets = Array(chain.assets)
        guard
            let dexId,
            let baseAsset = chainAssets.first(where: { $0.currencyId == liquidityPair.baseAssetId }),
            let targetAsset = chainAssets.first(where: { $0.currencyId == liquidityPair.targetAssetId })
        else {
            return
        }

        let baseAssetInfo = PooledAssetInfo(id: liquidityPair.baseAssetId, precision: Int16(baseAsset.precision))
        let targetAssetInfo = PooledAssetInfo(id: liquidityPair.targetAssetId, precision: Int16(targetAsset.precision))

        let supplyLiquidityInfo = SupplyLiquidityInfo(
            dexId: dexId,
            baseAsset: baseAssetInfo,
            targetAsset: targetAssetInfo,
            baseAssetAmount: inputData.baseAssetAmount,
            targetAssetAmount: inputData.targetAssetAmount,
            slippage: inputData.slippageTolerance
        )

        interactor.estimateFee(supplyLiquidityInfo: supplyLiquidityInfo)
    }

    private func checkLoadingState() {
        changeViewLoadingState(submissionState == .submitting || !loadingCollector.isReady)
    }

    private func changeViewLoadingState(_ isLoading: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.view?.setButtonLoadingState(isLoading: isLoading)
        }
    }

    private func provideFeeViewModel() {
        guard let swapFromFee = networkFee, let xorChainAsset = chain.utilityChainAssets().first else {
            networkFeeViewModel = nil
            DispatchQueue.main.async { [weak self] in self?.view?.didReceiveNetworkFee(fee: nil) }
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
            self.view?.didReceiveNetworkFee(fee: feeViewModel)
        }

        networkFeeViewModel = feeViewModel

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

    private func createBalanceViewModelFactory(for chainAsset: ChainAsset) -> BalanceViewModelFactory {
        let assetInfo = chainAsset.asset.displayInfo(with: chainAsset.chain.icon)
        let balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: assetInfo,
            selectedMetaAccount: wallet
        )
        return balanceViewModelFactory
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

    private func validateAndSubmit(_ info: SupplyLiquidityInfo) {
        let validators = [
            dataValidatingFactory.has(fee: networkFee, locale: selectedLocale, onError: nil),
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: xorBalance), feeAndTip: networkFee,
                sendAmount: .zero, locale: selectedLocale
            ),
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: swapFromBalance),
                feeAndTip: swapFromChainAsset?.isUtility == true ? networkFee : .zero,
                sendAmount: info.baseAssetAmount, locale: selectedLocale
            ),
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: swapToBalance),
                feeAndTip: swapToChainAsset?.isUtility == true ? networkFee : .zero,
                sendAmount: info.targetAssetAmount, locale: selectedLocale
            )
        ]
        guard let view else { return }
        let attempt = UUID()
        reviewId = attempt
        let reviewedFee = networkFee
        let reviewedBalances = [xorBalance, swapFromBalance, swapToBalance]
        DataValidationRunner(validators: validators).runValidation { [weak self, weak view] in
            guard let self, let view, self.view === view, self.reviewId == attempt, self.submissionState == .idle else { return }
            self.submissionState = .authorizing
            self.submissionAuthorizer.authorizeSubmission(from: view) { [weak self, weak view] granted in
                guard let self, self.reviewId == attempt, self.submissionState == .authorizing else { return }
                self.submissionState = .idle
                guard granted, let view, self.view === view, self.networkFee == reviewedFee,
                      [self.xorBalance, self.swapFromBalance, self.swapToBalance] == reviewedBalances,
                      ReviewedLiquidityPoolExecutionAuthority.allowsSubmission(
                          remoteEnabled: MultiChainFeaturePolicy.current.polkaswapMutationsEnabled
                      ) else { return }
                self.submissionState = .submitting
                self.checkLoadingState()
                self.interactor.submit(supplyLiquidityInfo: info)
            }
        }
    }

    private func provideViewModel() {
        let viewModel = viewModelFactory.buildViewModel(
            slippage: inputData.slippageTolerance,
            apy: apyInfo,
            liquidityPair: liquidityPair,
            chain: chain
        )

        view?.didReceiveViewModel(viewModel)
    }

    private func provideConfirmationViewModel() {
        let viewModel = viewModelFactory.buildViewModel(
            baseAssetAmount: inputData.baseAssetAmount,
            targetAssetAmount: inputData.targetAssetAmount,
            liquidityPair: liquidityPair,
            chain: chain,
            locale: selectedLocale
        )

        view?.didReceiveConfirmationViewModel(viewModel)
    }
}

// MARK: - LiquidityPoolSupplyConfirmViewOutput

extension LiquidityPoolSupplyConfirmPresenter: LiquidityPoolSupplyConfirmViewOutput {
    func didTapBackButton() {
        reviewId = UUID()
        if submissionState != .submitting { submissionState = .completed }
        router.dismiss(view: view)
    }

    func didTapApyInfo() {
        router.presentInfo(
            message: R.string.localizable.lpApyAlertText(preferredLanguages: selectedLocale.rLanguages),
            title: R.string.localizable.lpApyAlertTitle(preferredLanguages: selectedLocale.rLanguages),
            from: view
        )
    }

    func didTapFeeInfo() {
        router.presentInfo(
            message: R.string.localizable.lpNetworkFeeAlertText(preferredLanguages: selectedLocale.rLanguages),
            title: R.string.localizable.lpNetworkFeeAlertTitle(preferredLanguages: selectedLocale.rLanguages),
            from: view
        )
    }

    func didTapConfirmButton() {
        guard submissionState == .idle, inputData.baseAssetAmount > 0, inputData.targetAssetAmount > 0 else { return }
        guard MultiChainFeaturePolicy.current.polkaswapMutationsEnabled else {
            router.presentInfo(
                message: "Liquidity actions are temporarily disabled by the remote safety switch.",
                title: "Liquidity actions paused",
                from: view
            )
            return
        }
        guard ReviewedLiquidityPoolExecutionAuthority.allowsSubmission(remoteEnabled: true) else {
            router.presentInfo(
                message: ReviewedLiquidityPoolExecutionAuthority.unavailableReason,
                title: "Liquidity actions unavailable",
                from: view
            )
            return
        }
        let chainAssets = Array(chain.assets)
        guard
            let dexId,
            let baseAsset = chainAssets.first(where: { $0.currencyId == liquidityPair.baseAssetId }),
            let targetAsset = chainAssets.first(where: { $0.currencyId == liquidityPair.targetAssetId })
        else {
            return
        }

        let baseAssetInfo = PooledAssetInfo(id: liquidityPair.baseAssetId, precision: Int16(baseAsset.precision))
        let targetAssetInfo = PooledAssetInfo(id: liquidityPair.targetAssetId, precision: Int16(targetAsset.precision))

        let supplyLiquidityInfo = SupplyLiquidityInfo(
            dexId: dexId,
            baseAsset: baseAssetInfo,
            targetAsset: targetAssetInfo,
            baseAssetAmount: inputData.baseAssetAmount,
            targetAssetAmount: inputData.targetAssetAmount,
            slippage: inputData.slippageTolerance
        )

        validateAndSubmit(supplyLiquidityInfo)
    }

    func didLoad(view: LiquidityPoolSupplyConfirmViewInput) {
        self.view = view
        interactor.setup(with: self)
    }

    func handleViewAppeared() {
        checkLoadingState()

        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceiveNetworkFee(fee: nil)
            self?.provideViewModel()
            self?.provideConfirmationViewModel()
        }

        refreshFee()
    }
}

// MARK: - LiquidityPoolSupplyConfirmInteractorOutput

extension LiquidityPoolSupplyConfirmPresenter: LiquidityPoolSupplyConfirmInteractorOutput {
    func didReceivePoolAPY(apyInfo: PoolApyInfo?) {
        self.apyInfo = apyInfo ?? .unavailable
        provideViewModel()
    }

    func didReceivePoolApyError(error: Error) {
        logger.customError(error)
        apyInfo = apyInfo ?? .unavailable
        provideViewModel()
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
        provideFeeViewModel()
        feeRetry.schedule { [weak self] in self?.refreshFee() }
        checkLoadingState()
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset) {
        let balance: Decimal?
        switch result {
        case let .success(accountInfo):
            balance = accountInfo.flatMap {
                Decimal.fromSubstrateAmount($0.data.sendAvailable, precision: Int16(chainAsset.asset.precision))
            } ?? .zero
        case let .failure(error):
            balance = nil
            logger.customError(error)
        }
        if swapFromChainAsset == chainAsset { swapFromBalance = balance }
        if swapToChainAsset == chainAsset { swapToBalance = balance }
        if chain.utilityChainAssets().first == chainAsset { xorBalance = balance }
    }

    func didReceiveTransactionHash(_ hash: String) {
        guard submissionState == .submitting else { return }
        submissionState = .completed
        didSubmitTransactionClosure(hash)
        changeViewLoadingState(false)

        guard let utilityChainAsset = chain.utilityChainAssets().first else {
            return
        }

        router.complete(on: view, title: hash, chainAsset: utilityChainAsset)
    }

    func didReceiveSubmitError(error: Error) {
        guard submissionState == .submitting else { return }
        // An unknown outcome ends the screen; a held or refused deposit may be tried again.
        submissionState = FWTransferEvents.failure(error) == .outcomeUnknown ? .completed : .idle
        changeViewLoadingState(false)
        if router.presentPendingSend(error, from: view, locale: selectedLocale) {
            return
        }
        router.present(error: error, from: view, locale: selectedLocale)
    }
}

// MARK: - Localizable

extension LiquidityPoolSupplyConfirmPresenter: Localizable {
    func applyLocalization() {}
}

extension LiquidityPoolSupplyConfirmPresenter: LiquidityPoolSupplyConfirmModuleInput {}
