import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class PolkaswapPresenterFixture {
    let data = PolkaswapContractFixture()
    let interactor = PolkaswapPresenterInteractor()
    let router = PolkaswapPresenterRouter()
    let view = PolkaswapPresenterView()
    let presenter: PolkaswapAdjustmentPresenter

    init(variant: SwapVariant = .desiredInput) throws {
        let validating = SendDataValidatingFactory(presentable: router)
        validating.view = view
        presenter = try PolkaswapAdjustmentPresenter(
            wallet: data.wallet, xorChainAsset: data.native,
            swapChainAsset: variant == .desiredInput ? data.from : data.toAsset,
            viewModelFactory: data.factory, dataValidatingFactory: validating,
            interactor: interactor, router: router, swapVariant: variant,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        presenter.didLoad(view: view)
    }

    func selectPair() {
        presenter.assetSelection(didCompleteWith: data.from, contextTag: 0)
        presenter.assetSelection(didCompleteWith: data.toAsset, contextTag: 1)
        presenter.didReceiveSettings(settings: data.settings)
    }

    func balances() {
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: data.native)
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 100_000)), for: data.from)
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 1_000_000)), for: data.toAsset)
        presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
    }
}

final class PolkaswapPresenterInteractor: PolkaswapAdjustmentInteractorInput {
    struct FeeRequest {
        let from: String
        let destination: String
        let variant: SwapVariant
        let amount: SwapAmount
    }

    weak var output: PolkaswapAdjustmentInteractorOutput?
    var setups = 0
    var pairs: [(ChainAsset?, ChainAsset?)] = []
    var quotes: [PolkaswapQuoteParams] = []
    var fees: [FeeRequest] = []
    var subscriptions = 0
    var disclaimerRequests = 0
    var onQuote: ((PolkaswapQuoteParams) -> Void)?
    var onDisclaimer: (() -> Void)?
    func setup(with output: PolkaswapAdjustmentInteractorOutput) {
        self.output = output; setups += 1
    }

    func didReceive(_ fromChainAsset: ChainAsset?, _ toChainAsset: ChainAsset?) {
        pairs.append((fromChainAsset, toChainAsset))
    }

    func fetchQuotes(with params: PolkaswapQuoteParams) {
        quotes.append(params); onQuote?(params)
    }

    func subscribeOnBlocks() {
        subscriptions += 1
    }

    // Required by PolkaswapAdjustmentInteractorInput.
    // swiftlint:disable:next function_parameter_count
    func estimateFee(
        dexId _: String, fromAssetId: String, toAssetId: String, swapVariant: SwapVariant,
        swapAmount: SwapAmount, filter _: PolkaswapLiquidityFilterMode, liquiditySourceType _: LiquiditySourceType
    ) {
        fees.append(FeeRequest(from: fromAssetId, destination: toAssetId, variant: swapVariant, amount: swapAmount))
    }

    func fetchDisclaimerVisible() {
        disclaimerRequests += 1; onDisclaimer?()
    }
}

final class PolkaswapPresenterView: UIViewController, PolkaswapAdjustmentViewInput, Localizable {
    var presentedText: [String] = []
    override func present(_ controller: UIViewController, animated _: Bool, completion: (() -> Void)? = nil) {
        controller.loadViewIfNeeded()
        func labels(in view: UIView) -> [String] {
            let own = (view as? UILabel)?.text.map { [$0] } ?? []
            return own + view.subviews.flatMap { labels(in: $0) }
        }
        presentedText.append(([controller.title ?? ""] + labels(in: controller.view)).joined(separator: "\n"))
        completion?()
    }

    var markets: [LiquiditySourceType] = []
    var fromInputs: [IAmountInputViewModel?] = []
    var toInputs: [IAmountInputViewModel?] = []
    var fromBalances: [AssetBalanceViewModelProtocol?] = []
    var toBalances: [AssetBalanceViewModelProtocol?] = []
    var fees: [BalanceViewModelProtocol?] = []
    var details: [PolkaswapAdjustmentDetailsViewModel?] = []
    var loading: [Bool] = []
    var variants: [SwapVariant] = []
    var updates = 0
    var bannerHides = 0
    func didReceive(market: LiquiditySourceType) {
        markets.append(market)
    }

    func didReceiveSwapFrom(viewModel: AssetBalanceViewModelProtocol?) {
        fromBalances.append(viewModel)
    }

    func didReceiveSwapTo(viewModel: AssetBalanceViewModelProtocol?) {
        toBalances.append(viewModel)
    }

    func didReceiveSwapFrom(amountInputViewModel: IAmountInputViewModel?) {
        fromInputs.append(amountInputViewModel)
    }

    func didReceiveSwapTo(amountInputViewModel: IAmountInputViewModel?) {
        toInputs.append(amountInputViewModel)
    }

    func didReceiveNetworkFee(fee: BalanceViewModelProtocol?) {
        fees.append(fee)
    }

    func didUpdating() {
        updates += 1
    }

    func didReceive(variant: SwapVariant) {
        variants.append(variant)
    }

    func didReceiveDetails(viewModel: PolkaswapAdjustmentDetailsViewModel?) {
        details.append(viewModel)
    }

    func setButtonLoadingState(isLoading: Bool) {
        loading.append(isLoading)
    }

    func hideBanners() {
        bannerHides += 1
    }

    func applyLocalization() {}
}
