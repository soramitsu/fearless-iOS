import BigInt
import SSFModels
import SSFPools
import SSFPolkaswap
@testable import fearless
import XCTest

final class SupplyConfirmFeeOutput: LiquidityPoolSupplyConfirmInteractorOutput {
    var didReceiveFee: ((BigUInt) -> Void)?
    var didReceiveFeeError: ((Error) -> Void)?
    func didReceiveFee(_ fee: BigUInt) { didReceiveFee?(fee) }
    func didReceiveFeeError(_ error: Error) { didReceiveFeeError?(error) }
    func didReceiveAccountInfo(result _: Result<AccountInfo?, Error>, for _: ChainAsset) {}
    func didReceivePoolAPY(apyInfo _: PoolApyInfo?) {}
    func didReceivePoolApyError(error _: Error) {}
    func didReceiveTransactionHash(_: String) {}
    func didReceiveSubmitError(error _: Error) {}
}

final class SupplyConfirmFeeRequestFixture {
    let data = PolkaswapContractFixture()
    let operations = SupplyHeldOperations()
    let output = SupplyConfirmFeeOutput()
    let interactor: LiquidityPoolSupplyConfirmInteractor
    init() {
        let service = fearless.PolkaswapLiquidityPoolService(
            upstream: LiquidityUpstreamDouble(), poolStorage: LiquidityStorageDouble(), chain: data.chain
        )
        interactor = LiquidityPoolSupplyConfirmInteractor(
            lpOperationService: operations, lpDataService: service,
            liquidityPair: LiquidityPair(
                pairId: "aaa-bbb",
                chainId: data.chain.chainId,
                baseAssetId: "aaa",
                targetAssetId: "bbb"
            ),
            chain: data.chain, accountInfoSubscriptionAdapter: LiquidityQuietSubscription()
        )
    }

    func info(_ amount: Decimal) -> SupplyLiquidityInfo {
        SupplyLiquidityInfo(
            dexId: "0",
            baseAsset: PooledAssetInfo(id: "aaa", precision: 3),
            targetAsset: PooledAssetInfo(id: "bbb", precision: 4),
            baseAssetAmount: amount,
            targetAssetAmount: amount * 2,
            slippage: 0.5
        )
    }
}
