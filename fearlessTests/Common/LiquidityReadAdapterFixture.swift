import BigInt
import SSFModels
import SSFPools
@testable import SSFPolkaswap
import SSFStorageQueryKit
import SSFUtils
@testable import fearless
import XCTest

final class LiquidityReadUpstream: SSFPolkaswap.PolkaswapLiquidityPoolService {
    var available: Result<[LiquidityPair], Error> = .success([])
    var user: Result<[AccountPool], Error> = .success([])
    var apy: Result<[PoolApyInfo], Error> = .success([])
    var requestedAccounts: [Data] = []
    var availableCalls = 0
    var apyCalls = 0

    func fetchAvailablePools() async throws -> [LiquidityPair] {
        availableCalls += 1
        return try available.get()
    }

    func fetchUserPools(accountId: Data) async throws -> [AccountPool] {
        requestedAccounts.append(accountId)
        return try user.get()
    }

    func fetchPoolsAPY() async throws -> [PoolApyInfo] {
        apyCalls += 1
        return try apy.get()
    }

    func fetchReserves(pools _: [LiquidityPair]) async throws -> [PolkaswapPoolReservesInfo] {
        throw CommonError.internal
    }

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
}

final class LiquidityReadStorage: PoolXykStorage {
    var issuance: Result<TotalIssuanceByReservesId, Error> = .success([:])
    var reserveValues: Result<[PolkaswapPoolReservesInfo], Error> = .success([])
    var reserveRequests: [[AssetIdPair]] = []
    var requestedChainIds: [String] = []

    func totalIssuance(chain: ChainModel) async throws -> TotalIssuanceByReservesId {
        requestedChainIds.append(chain.chainId)
        return try issuance.get()
    }

    func reserves(pairs: [AssetIdPair], chain: ChainModel) async throws -> [PolkaswapPoolReservesInfo] {
        reserveRequests.append(pairs)
        requestedChainIds.append(chain.chainId)
        return try reserveValues.get()
    }

    func accountPools(accountId _: Data, chain _: ChainModel) async throws -> [UserPool] {
        throw CommonError.internal
    }

    func properties(pairs _: [AssetIdPair], chain _: ChainModel) async throws
        -> [AssetIdPair: LiquidityPoolProperties] {
        throw CommonError.internal
    }

    func properties(baseAssetIds _: [SSFPolkaswap.PolkaswapDexInfoAssetId], chain _: ChainModel) async throws
        -> [AssetIdPair: LiquidityPoolProperties] {
        throw CommonError.internal
    }

    func poolProviders(properties _: [LiquidityPoolProperties], accountId _: Data, chain _: ChainModel) async throws
        -> [PoolProvidersStorageKey: BigUInt] {
        throw CommonError.internal
    }

    func subscribeTotalIssuance(chain _: ChainModel) async
        -> AsyncThrowingStream<CachedStorageResponse<TotalIssuanceByReservesId>, Error> {
        AsyncThrowingStream { $0.finish(throwing: CommonError.internal) }
    }

    func subscribeProperties(baseAssetIds _: [SSFPolkaswap.PolkaswapDexInfoAssetId], chain _: ChainModel) async
        -> AsyncThrowingStream<CachedStorageResponse<[AssetIdPair: LiquidityPoolProperties]>, Error> {
        AsyncThrowingStream { $0.finish(throwing: CommonError.internal) }
    }

    func subscribeProperties(pairs _: [AssetIdPair], chain _: ChainModel) async throws
        -> AsyncThrowingStream<CachedStorageResponse<[AssetIdPair: LiquidityPoolProperties]>, Error> {
        throw CommonError.internal
    }

    func subscribeAccountPools(accountId _: Data, chain _: ChainModel) async
        -> AsyncThrowingStream<CachedStorageResponse<[ScaleTuple<
            Data, SSFUtils.SoraAssetId
        >: [SSFUtils.SoraAssetId]]>, Error> {
        AsyncThrowingStream { $0.finish(throwing: CommonError.internal) }
    }

    func subscribeReserves(pairs _: [AssetIdPair], chain _: ChainModel) async throws
        -> AsyncThrowingStream<CachedStorageResponse<[AssetIdPair: PolkaswapPoolReserves]>, Error> {
        throw CommonError.internal
    }
}

final class LiquidityReadAdapterFixture {
    let chain = PolkaswapContractFixture().chain
    let upstream = LiquidityReadUpstream()
    let storage = LiquidityReadStorage()
    let account = Data(repeating: 0x31, count: 32)
    let error = NSError(domain: "public liquidity read fixture", code: 43)
    let pair = AssetIdPair(baseAssetIdCode: "aaa", targetAssetIdCode: "bbb")

    var service: fearless.PolkaswapLiquidityPoolService {
        fearless.PolkaswapLiquidityPoolService(upstream: upstream, poolStorage: storage, chain: chain)
    }

    func pool(base: String = "aaa", target: String = "bbb", id: String = "pool") -> LiquidityPair {
        LiquidityPair(pairId: id, chainId: chain.chainId, baseAssetId: base, targetAssetId: target)
    }

    func accountPool(base: String = "aaa", target: String = "bbb", id: String = "account-pool") -> AccountPool {
        AccountPool(
            poolId: id, accountId: account.toHex(), chainId: chain.chainId,
            baseAssetId: base, targetAssetId: target, apy: 4,
            baseAssetPooled: 12, targetAssetPooled: 24, accountPoolShare: 3, reservesId: "01"
        )
    }

    func reserves(id: String = "aaa-bbb", amount: BigUInt = 123_456_789) -> PolkaswapPoolReservesInfo {
        PolkaswapPoolReservesInfo(poolId: id, reserves: PolkaswapPoolReserves(reserves: amount, fee: 7_654_321))
    }

    func collect<T>(_ stream: AsyncStream<T>) async -> [T] {
        var values: [T] = []
        for await value in stream {
            values.append(value)
        }
        return values
    }

    func expectFailure<T>(
        _ operation: () async throws -> T,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await operation()
            XCTFail("Expected upstream read failure", file: file, line: line)
        } catch {
            XCTAssertEqual(error as NSError, self.error, file: file, line: line)
        }
    }
}
