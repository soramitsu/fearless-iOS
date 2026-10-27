import BigInt
import SoraFoundation
import SSFModels
import SSFPools
@testable import SSFPolkaswap
import XCTest
@testable import fearless

final class LiquidityRemoveFixture {
    let data = PolkaswapContractFixture()
    let interactor = LiquidityRemoveInteractorSpy()
    let router = LiquidityRemoveRouterSpy()
    let view = LiquidityRemoveViewSpy()
    let presenter: LiquidityPoolRemoveLiquidityPresenter
    let pair: LiquidityPair

    init() throws {
        pair = LiquidityPair(
            pairId: "aaa-bbb",
            chainId: data.chain.chainId,
            baseAssetId: "aaa",
            targetAssetId: "bbb"
        )
        let validation = SendDataValidatingFactory(presentable: router)
        validation.view = view
        presenter = try LiquidityPoolRemoveLiquidityPresenter(
            interactor: interactor, router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            wallet: data.wallet, logger: Logger.shared, chain: data.chain, liquidityPair: pair,
            dataValidatingFactory: validation, confirmViewModelFactory: nil,
            removeInfo: nil, didSubmitTransactionClosure: { _ in }
        )
        presenter.didLoad(view: view as LiquidityPoolRemoveLiquidityViewInput)
        presenter.handleViewAppeared()
    }

    func ready() {
        presenter.didReceiveUserPool(pool: pool())
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 100_000)), for: data.from)
        presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 2_000_000)),
            for: data.toAsset
        )
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: data.native)
        presenter.didReceivePoolReserves(reserves: reserves())
        presenter.didReceiveTotalIssuance(totalIssuance: 10000)
        presenter.didReceiveFee(100)
    }

    func pool(base: Decimal? = 10, target: Decimal? = 20) -> AccountPool {
        AccountPool(
            poolId: pair.pairId,
            accountId: data.wallet.substrateAccountId?.toHex() ?? "",
            chainId: data.chain.chainId,
            baseAssetId: "aaa",
            targetAssetId: "bbb",
            apy: 5,
            baseAssetPooled: base,
            targetAssetPooled: target,
            accountPoolShare: 10,
            reservesId: "reserve"
        )
    }

    func reserves(base: BigUInt = 100_000, target: BigUInt = 2_000_000) -> PolkaswapPoolReservesInfo {
        PolkaswapPoolReservesInfo(
            poolId: pair.pairId,
            reserves: PolkaswapPoolReserves(reserves: base, fee: target)
        )
    }
}

final class LiquidityRemoveInteractorSpy: LiquidityPoolRemoveLiquidityInteractorInput {
    weak var output: LiquidityPoolRemoveLiquidityInteractorOutput?
    var setups = 0
    var fees: [RemoveLiquidityInfo] = []
    var submissions: [RemoveLiquidityInfo] = []
    func setup(with output: LiquidityPoolRemoveLiquidityInteractorOutput) { self.output = output; setups += 1
    }

    func cancelFeeEstimate() {}

    func estimateFee(removeLiquidityInfo: RemoveLiquidityInfo) { fees.append(removeLiquidityInfo) }
    func submit(removeLiquidityInfo: RemoveLiquidityInfo) { submissions.append(removeLiquidityInfo) }
}
