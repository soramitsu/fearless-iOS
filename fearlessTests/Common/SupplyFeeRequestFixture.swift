import BigInt
import SSFModels
import SSFPools
import SSFPolkaswap
@testable import fearless
import XCTest

actor SupplyHeldOperations: PoolsOperationService {
    var pending: [Decimal: CheckedContinuation<BigUInt, Error>] = [:]
    var didRequest: (() -> Void)?
    func setRequestHandler(_ handler: @escaping () -> Void) { didRequest = handler }
    func estimateFee(liquidityOperation: PoolOperation) async throws -> BigUInt {
        guard case let .substrateSupplyLiquidity(info) = liquidityOperation
        else { throw CommonError.internal }
        return try await withCheckedThrowingContinuation { continuation in
            pending[info.baseAssetAmount] = continuation
            didRequest?()
        }
    }
    func finish(amount: Decimal, result: Result<BigUInt, Error>) {
        pending.removeValue(forKey: amount)?.resume(with: result)
    }
    func submit(liquidityOperation _: PoolOperation) async throws -> String { throw CommonError.internal }
}

final class SupplyFeeOutput: LiquidityPoolSupplyInteractorOutput {
    var didReceiveFee: ((BigUInt) -> Void)?
    var didReceiveFeeError: ((Error) -> Void)?
    func didReceiveFee(_ fee: BigUInt) { didReceiveFee?(fee) }
    func didReceiveFeeError(_ error: Error) { didReceiveFeeError?(error) }
    func didReceiveAccountInfo(result _: Result<AccountInfo?, Error>, for _: ChainAsset) {}
    func didReceivePoolAPY(apyInfo _: PoolApyInfo?) {}
    func didReceivePoolApyError(error _: Error) {}
    func didReceiveLiquidityPairs(pairs _: [LiquidityPair]?) {}
    func didReceiveLiquidityPairsError(error _: Error) {}
    func didReceivePoolReserves(reserves _: PolkaswapPoolReservesInfo?) {}
    func didReceivePoolReservesError(error _: Error) {}
}

final class SupplyFeeRequestFixture {
    let data = PolkaswapContractFixture()
    let operations = SupplyHeldOperations()
    let output = SupplyFeeOutput()
    let interactor: LiquidityPoolSupplyInteractor
    init() {
        let service = fearless.PolkaswapLiquidityPoolService(
            upstream: LiquidityUpstreamDouble(), poolStorage: LiquidityStorageDouble(), chain: data.chain
        )
        interactor = LiquidityPoolSupplyInteractor(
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
