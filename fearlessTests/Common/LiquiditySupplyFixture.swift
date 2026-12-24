import BigInt
import SoraFoundation
import SSFModels
import SSFPools
@testable import SSFPolkaswap
import XCTest
@testable import fearless

final class LiquiditySupplyFixture {
    let data = PolkaswapContractFixture()
    let interactor = LiquiditySupplyInteractorSpy()
    let router = LiquiditySupplyRouterSpy()
    let view = LiquiditySupplyViewSpy()
    let presenter: LiquidityPoolSupplyPresenter
    let pair: LiquidityPair

    init(availablePairs: Bool = true, balancesArriveFirst: Bool = false) throws {
        pair = LiquidityPair(
            pairId: "aaa-bbb",
            chainId: data.chain.chainId,
            baseAssetId: "aaa",
            targetAssetId: "bbb"
        )
        let validation = SendDataValidatingFactory(presentable: router)
        validation.view = view
        presenter = try LiquidityPoolSupplyPresenter(
            interactor: interactor, router: router, liquidityPair: pair,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            chain: data.chain, logger: Logger.shared, wallet: data.wallet,
            dataValidatingFactory: validation, viewModelFactory: LiquidityPoolSupplyViewModelFactoryDefault(),
            availablePairs: availablePairs ? [pair] : nil, didSubmitTransactionClosure: { _ in }
        )
        presenter.didLoad(view: view)
        if balancesArriveFirst { receiveBalances() }
        presenter.handleViewAppeared()
    }

    func ready() {
        receiveBalances()
        presenter.didReceivePoolReserves(reserves: reserves())
        presenter.didReceiveFee(100)
    }

    func receiveBalances() {
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 100_000)), for: data.from)
        presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 2_000_000)),
            for: data.toAsset
        )
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: data.native)
    }

    func readyForPreview() {
        ready()
        presenter.updateFromAmount(2)
        presenter.didReceiveFee(100)
    }

    func reserves(base: BigUInt = 100_000, target: BigUInt = 2_000_000) -> PolkaswapPoolReservesInfo {
        PolkaswapPoolReservesInfo(
            poolId: pair.pairId,
            reserves: PolkaswapPoolReserves(reserves: base, fee: target)
        )
    }
}

final class LiquiditySupplyInteractorSpy: LiquidityPoolSupplyInteractorInput {
    weak var output: LiquidityPoolSupplyInteractorOutput?
    var setups = 0
    var poolRequests = 0
    var fees: [SupplyLiquidityInfo] = []
    func setup(with output: LiquidityPoolSupplyInteractorOutput) { self.output = output; setups += 1 }
    func estimateFee(supplyLiquidityInfo: SupplyLiquidityInfo) { fees.append(supplyLiquidityInfo) }
    func fetchPools() { poolRequests += 1 }
    func cancelFeeEstimate() {}
}
