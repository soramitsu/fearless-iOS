import BigInt
import SSFModels
import SSFPools
import SSFPolkaswap
import SSFStorageQueryKit
import SSFUtils
@testable import fearless

final class LiquidityUpstreamDouble: SSFPolkaswap.PolkaswapLiquidityPoolService {
    func subscribeAvailablePools() async throws
        -> AsyncThrowingStream<CachedStorageResponse<[LiquidityPair]>, Error> {
        throw CommonError.internal
    }

    func subscribeUserPools(accountId _: Data) async throws
        -> AsyncThrowingStream<CachedStorageResponse<[LiquidityPair]>, Error> {
        throw CommonError.internal
    }

    func subscribePoolReserves(pools _: [LiquidityPair]) async throws
        -> AsyncThrowingStream<CachedStorageResponse<[PolkaswapPoolReservesInfo]>, Error> {
        throw CommonError.internal
    }

    func fetchAvailablePools() async throws -> [LiquidityPair] { [] }
    func fetchUserPools(accountId _: Data) async throws -> [AccountPool] { [] }
    func fetchPoolsAPY() async throws -> [PoolApyInfo] { [] }
    func fetchReserves(pools _: [LiquidityPair]) async throws -> [PolkaswapPoolReservesInfo] { [] }
}

final class LiquidityStorageDouble: PoolXykStorage {
    var issuance: TotalIssuanceByReservesId = [:]
    func totalIssuance(chain _: ChainModel) async throws -> TotalIssuanceByReservesId { issuance }
    func accountPools(accountId _: Data, chain _: ChainModel) async throws -> [UserPool] { [] }
    func properties(
        pairs _: [AssetIdPair],
        chain _: ChainModel
    ) async throws -> [AssetIdPair: LiquidityPoolProperties] { [:] }
    func poolProviders(
        properties _: [LiquidityPoolProperties],
        accountId _: Data,
        chain _: ChainModel
    ) async throws -> [PoolProvidersStorageKey: BigUInt] { [:] }
    func reserves(
        pairs _: [AssetIdPair],
        chain _: ChainModel
    ) async throws -> [PolkaswapPoolReservesInfo] { [] }
    func properties(
        baseAssetIds _: [SSFPolkaswap.PolkaswapDexInfoAssetId],
        chain _: ChainModel
    ) async throws -> [AssetIdPair: LiquidityPoolProperties] { [:] }
    func subscribeTotalIssuance(chain _: ChainModel) async
        -> AsyncThrowingStream<CachedStorageResponse<TotalIssuanceByReservesId>, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func subscribeProperties(
        baseAssetIds _: [SSFPolkaswap.PolkaswapDexInfoAssetId],
        chain _: ChainModel
    ) async
        -> AsyncThrowingStream<CachedStorageResponse<[AssetIdPair: LiquidityPoolProperties]>, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func subscribeAccountPools(
        accountId _: Data,
        chain _: ChainModel
    ) async
        -> AsyncThrowingStream<CachedStorageResponse<[ScaleTuple<
            Data,
            SSFUtils.SoraAssetId
        >: [SSFUtils.SoraAssetId]]>, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func subscribeProperties(
        pairs _: [AssetIdPair],
        chain _: ChainModel
    ) async throws
        -> AsyncThrowingStream<CachedStorageResponse<[AssetIdPair: LiquidityPoolProperties]>, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func subscribeReserves(
        pairs _: [AssetIdPair],
        chain _: ChainModel
    ) async throws
        -> AsyncThrowingStream<CachedStorageResponse<[AssetIdPair: PolkaswapPoolReserves]>, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}
