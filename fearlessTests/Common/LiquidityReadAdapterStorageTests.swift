import BigInt
import SSFPools
@testable import SSFPolkaswap
@testable import fearless
import XCTest

final class LiquidityReadAdapterStorageTests: XCTestCase {
    func testSingleReserveLookupSelectsExactPoolAndForwardsChain() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.reserveValues = .success([
            fixture.reserves(id: "other", amount: 90), fixture.reserves(amount: 123_456_789)
        ])
        let stream = try await fixture.service.subscribePoolReserves(assetIdPair: fixture.pair)
        let values = await fixture.collect(stream)
        XCTAssertEqual(values.count, 1)
        let reserves = try XCTUnwrap(values.first?.value)
        XCTAssertEqual(reserves.poolId, fixture.pair.poolId)
        XCTAssertEqual(reserves.reserves.reserves, 123_456_789)
        XCTAssertEqual(reserves.reserves.fee, 7_654_321)
        XCTAssertEqual(fixture.storage.reserveRequests, [[fixture.pair]])
        XCTAssertEqual(fixture.storage.requestedChainIds, [fixture.chain.chainId])
        guard case .remote = try XCTUnwrap(values.first).type else { return XCTFail("Expected remote reserves") }
    }

    func testMissingReserveLookupThrowsInsteadOfCreatingAnEmptyPool() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.reserveValues = .success([fixture.reserves(id: "other")])
        do {
            _ = try await fixture.service.subscribePoolReserves(assetIdPair: fixture.pair)
            XCTFail("Missing reserve identity must fail")
        } catch {
            XCTAssertTrue(error is PoolXykStorageError)
        }
    }

    func testDuplicateReserveIdentityThrowsInsteadOfSelectingByOrder() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.reserveValues = .success([
            fixture.reserves(amount: 100), fixture.reserves(amount: 200)
        ])
        do {
            _ = try await fixture.service.subscribePoolReserves(assetIdPair: fixture.pair)
            XCTFail("Duplicate reserve identities must fail")
        } catch {
            XCTAssertTrue(error is PoolXykStorageError)
        }
    }

    func testReserveFailurePropagates() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.reserveValues = .failure(fixture.error)
        await fixture.expectFailure { try await fixture.service.subscribePoolReserves(assetIdPair: fixture.pair) }
    }

    func testBatchReserveRequestPreservesPairOrderingAndFinishesOneSnapshot() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.reserveValues = .success([
            fixture.reserves(), fixture.reserves(id: "ccc-ddd", amount: 900)
        ])
        let stream = try await fixture.service.subscribePoolsReserves(pools: [
            fixture.pool(), fixture.pool(base: "ccc", target: "ddd")
        ])
        let values = await fixture.collect(stream)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.first?.value?.map(\.poolId), ["aaa-bbb", "ccc-ddd"])
        XCTAssertEqual(fixture.storage.reserveRequests, [[
            fixture.pair, AssetIdPair(baseAssetIdCode: "ccc", targetAssetIdCode: "ddd")
        ]])
        XCTAssertEqual(fixture.storage.requestedChainIds, [fixture.chain.chainId])
    }

    func testBatchReserveFailurePropagates() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.reserveValues = .failure(fixture.error)
        await fixture.expectFailure { try await fixture.service.subscribePoolsReserves(pools: [fixture.pool()]) }
    }

    func testIssuanceLookupUsesExactBinaryReserveId() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.issuance = .success([Data([0, 1]): 99, Data([1]): 7])
        let value = try await fixture.service.fetchTotalIssuance(reservesId: Data([0, 1]))
        XCTAssertEqual(value, 99)
        XCTAssertEqual(fixture.storage.requestedChainIds, [fixture.chain.chainId])
    }

    func testIssuanceLookupReturnsNilForMissingReserveId() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.issuance = .success([Data([1]): 7])
        let value = try await fixture.service.fetchTotalIssuance(reservesId: Data([2]))
        XCTAssertNil(value)
    }

    func testIssuanceLookupPreservesZeroWithoutConfusingItWithMissing() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.issuance = .success([Data([1]): 0])
        let value = try await fixture.service.fetchTotalIssuance(reservesId: Data([1]))
        XCTAssertEqual(value, 0)
    }

    func testIssuanceLookupPreservesValuesBeyondFloatingPointPrecision() async throws {
        let fixture = LiquidityReadAdapterFixture()
        let amount = try XCTUnwrap(BigUInt("340282366920938463463374607431768211455"))
        fixture.storage.issuance = .success([Data([1]): amount])
        let value = try await fixture.service.fetchTotalIssuance(reservesId: Data([1]))
        XCTAssertEqual(value, amount)
    }

    func testIssuanceFailurePropagatesInsteadOfInventingZero() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.storage.issuance = .failure(fixture.error)
        await fixture.expectFailure { try await fixture.service.fetchTotalIssuance(reservesId: Data([1])) }
    }
}
