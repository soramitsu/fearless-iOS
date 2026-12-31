import BigInt
import SSFModels
import SSFPools
import SSFPolkaswap
@testable import fearless
import XCTest

actor LiquidityHeldOperations: PoolsOperationService {
    var pending: [Decimal: CheckedContinuation<BigUInt, Error>] = [:]
    var didRequest: (() -> Void)?
    func setRequestHandler(_ handler: @escaping () -> Void) { didRequest = handler }
    func estimateFee(liquidityOperation: PoolOperation) async throws -> BigUInt {
        guard case let .substrateRemoveLiquidity(info) = liquidityOperation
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

final class LiquidityFeeOutput: LiquidityPoolRemoveLiquidityInteractorOutput {
    var didReceiveFee: ((BigUInt) -> Void)?
    var didReceiveFeeError: ((Error) -> Void)?
    var didReceiveIssuance: ((BigUInt?) -> Void)?
    var didReceiveBalance: (() -> Void)?
    func didReceiveFee(_ fee: BigUInt) { didReceiveFee?(fee) }
    func didReceiveFeeError(_ error: Error) { didReceiveFeeError?(error) }
    func didReceiveTotalIssuance(totalIssuance: BigUInt?) { didReceiveIssuance?(totalIssuance) }
    func didReceiveAccountInfo(result _: Result<AccountInfo?, Error>, for _: ChainAsset) {
        didReceiveBalance?()
    }

    func didReceiveUserPool(pool _: AccountPool?) {}
    func didReceiveUserPoolError(error _: Error) {}
    func didReceivePoolReserves(reserves _: SSFPolkaswap.PolkaswapPoolReservesInfo?) {}
    func didReceivePoolReservesError(error _: Error) {}
    func didReceiveTotalIssuanceError(error _: Error) {}
    func didReceiveTransactionHash(_: String) {}
    func didReceiveSubmitError(error _: Error) {}
}

final class LiquidityQuietSubscription: AccountInfoSubscriptionAdapterProtocol {
    func subscribe(
        chainAsset _: ChainAsset,
        accountId _: Data,
        handler _: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?,
        notifyJustWhenUpdated _: Bool
    ) {}
    func subscribe(
        chainsAssets _: [ChainAsset],
        handler _: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?,
        notifyJustWhenUpdated _: Bool
    ) {}
    func reset() {}
    func unsubscribe(chainAsset _: ChainAsset) {}
    func update(wallet _: MetaAccountModel) {}
}

final class LiquidityFeeRequestFixture {
    let data = PolkaswapContractFixture()
    let operations = LiquidityHeldOperations()
    let output = LiquidityFeeOutput()
    let storage = LiquidityStorageDouble()
    let interactor: LiquidityPoolRemoveLiquidityInteractor

    init() {
        storage.issuance = [Data([1]): 100]
        let service = fearless.PolkaswapLiquidityPoolService(
            upstream: LiquidityUpstreamDouble(), poolStorage: storage, chain: data.chain
        )
        interactor = LiquidityPoolRemoveLiquidityInteractor(
            lpOperationService: operations, lpDataService: service,
            liquidityPair: LiquidityPair(
                pairId: "aaa-bbb",
                chainId: data.chain.chainId,
                baseAssetId: "aaa",
                targetAssetId: "bbb",
                reservesId: "01"
            ),
            chain: data.chain, accountInfoSubscriptionAdapter: LiquidityQuietSubscription(),
            wallet: data.wallet
        )
    }

    func info(_ amount: Decimal) -> RemoveLiquidityInfo {
        RemoveLiquidityInfo(
            dexId: "0", baseAsset: PooledAssetInfo(id: "aaa", precision: 3),
            targetAsset: PooledAssetInfo(id: "bbb", precision: 4), baseAssetAmount: amount,
            targetAssetAmount: amount * 2, baseAssetReserves: 100, totalIssuances: 10, slippage: 0.5
        )
    }
}
