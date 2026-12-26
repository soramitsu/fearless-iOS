import BigInt
import SoraFoundation
import SSFModels
import SSFPools
import UIKit
import XCTest
@testable import fearless

final class SupplyConfirmFixture {
    let data = PolkaswapContractFixture()
    let interactor = SupplyConfirmInteractorSpy()
    let router = SupplyConfirmRouterSpy()
    let view = SupplyConfirmViewSpy()
    let authorizer = CovHSendConfirmAuthorizer()
    let presenter: LiquidityPoolSupplyConfirmPresenter
    var submittedHashes: [String] { router.observedHashes }

    func ready() {
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 100_000)), for: data.from)
        presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 2_000_000)),
            for: data.toAsset
        )
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: data.native)
        presenter.didReceiveFee(100)
    }

    init(baseAmount: Decimal = 2, targetAmount: Decimal = 4) throws {
        let pair = LiquidityPair(
            pairId: "aaa-bbb",
            chainId: data.chain.chainId,
            baseAssetId: "aaa",
            targetAssetId: "bbb"
        )
        let validator = SendDataValidatingFactory(presentable: router)
        validator.view = view
        let completionRouter = router
        presenter = try LiquidityPoolSupplyConfirmPresenter(
            interactor: interactor, router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            dataValidatingFactory: validator, logger: Logger.shared, liquidityPair: pair,
            chain: data.chain,
            inputData: LiquidityPoolSupplyConfirmInputData(
                baseAssetAmount: baseAmount, targetAssetAmount: targetAmount, slippageTolerance: 0.5,
                availablePools: [pair]
            ),
            wallet: data.wallet, viewModelFactory: LiquidityPoolSupplyConfirmViewModelFactoryDefault(),
            didSubmitTransactionClosure: { completionRouter.observedHashes.append($0) },
            submissionAuthorizer: authorizer
        )
        presenter.didLoad(view: view)
        presenter.handleViewAppeared()
    }
}

final class SupplyConfirmInteractorSpy: LiquidityPoolSupplyConfirmInteractorInput {
    weak var output: LiquidityPoolSupplyConfirmInteractorOutput?
    var setups = 0
    var fees: [SupplyLiquidityInfo] = []
    var submissions: [SupplyLiquidityInfo] = []
    func setup(with output: LiquidityPoolSupplyConfirmInteractorOutput) { self.output = output; setups += 1 }
    func estimateFee(supplyLiquidityInfo: SupplyLiquidityInfo) { fees.append(supplyLiquidityInfo) }
    func submit(supplyLiquidityInfo: SupplyLiquidityInfo) { submissions.append(supplyLiquidityInfo) }
}

final class SupplyConfirmViewSpy: UIViewController, LiquidityPoolSupplyConfirmViewInput, Localizable {
    var fees: [BalanceViewModelProtocol?] = []
    var loading: [Bool] = []
    var models: [LiquidityPoolSupplyViewModel] = []
    var confirmations: [LiquidityPoolSupplyConfirmViewModel?] = []
    func applyLocalization() {}
    func didReceiveNetworkFee(fee: BalanceViewModelProtocol?) { fees.append(fee) }
    func setButtonLoadingState(isLoading: Bool) { loading.append(isLoading) }
    func didReceiveViewModel(_ viewModel: LiquidityPoolSupplyViewModel) { models.append(viewModel) }
    func didReceiveConfirmationViewModel(_ viewModel: LiquidityPoolSupplyConfirmViewModel?) {
        confirmations.append(viewModel)
    }
}
