import SSFPools
@testable import SSFPolkaswap
import SSFStorageQueryKit
@testable import fearless
import XCTest

final class LiquidityReadAdapterSnapshotTests: XCTestCase {
    func testAvailablePoolsEmitsOneRemoteSnapshotAndFinishes() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.available = .success([fixture.pool(id: "first"), fixture.pool(id: "second")])
        let stream = try await fixture.service.subscribeAvailablePools()
        let values = await fixture.collect(stream)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.first?.value?.map(\.pairId), ["first", "second"])
        guard case .remote = try XCTUnwrap(values.first).type else { return XCTFail("Expected remote snapshot") }
        XCTAssertEqual(fixture.upstream.availableCalls, 1)
    }

    func testEmptyAvailablePoolsIsAnEmptySnapshotRatherThanMissingValue() async throws {
        let fixture = LiquidityReadAdapterFixture()
        let values = await fixture.collect(try await fixture.service.subscribeAvailablePools())
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.first?.value?.count, 0)
    }

    func testAvailablePoolFailurePropagatesWithoutInventingEmptySuccess() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.available = .failure(fixture.error)
        await fixture.expectFailure { try await fixture.service.subscribeAvailablePools() }
    }

    func testUserSnapshotUsesExactAccountAndPreservesPositionMetadata() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.user = .success([fixture.accountPool()])
        let stream = try await fixture.service.subscribeUserPools(accountId: fixture.account)
        let values = await fixture.collect(stream)
        XCTAssertEqual(values.count, 1)
        let position = try XCTUnwrap(values.first?.value?.first)
        XCTAssertEqual(position.poolId, "account-pool")
        XCTAssertEqual(position.baseAssetPooled, 12)
        XCTAssertEqual(position.targetAssetPooled, 24)
        XCTAssertEqual(position.reservesId, "01")
        XCTAssertEqual(fixture.upstream.requestedAccounts, [fixture.account])
        guard case .remote = try XCTUnwrap(values.first).type else { return XCTFail("Expected remote snapshot") }
    }

    func testUserSnapshotFailureDoesNotReplacePositionsWithEmptySuccess() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.user = .failure(fixture.error)
        await fixture.expectFailure { try await fixture.service.subscribeUserPools(accountId: fixture.account) }
    }

    func testApySnapshotIncludesOnlyRequestedPoolIds() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.apy = .success([
            PoolApyInfo(poolId: "keep", apy: 3), PoolApyInfo(poolId: "other", apy: 90)
        ])
        let values = await fixture.collect(try await fixture.service.subscribePoolsAPY(poolIds: ["keep", "keep"]))
        XCTAssertEqual(values.count, 1)
        let quotes = try XCTUnwrap(values.first)
        XCTAssertEqual(quotes.count, 1)
        let quote = try XCTUnwrap(quotes.first?.value ?? nil)
        XCTAssertEqual(quote.poolId, "keep")
        XCTAssertEqual(quote.apy, 3)
        guard case .remote = try XCTUnwrap(quotes.first).type else { return XCTFail("Expected remote APY") }
        XCTAssertEqual(fixture.upstream.apyCalls, 1)
    }

    func testMissingApyRetainsUnknownValueInsteadOfInventingZero() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.apy = .success([PoolApyInfo(poolId: "keep", apy: nil)])
        let values = await fixture.collect(try await fixture.service.subscribePoolsAPY(poolIds: ["keep"]))
        let quote = try XCTUnwrap(values.first?.first?.value ?? nil)
        XCTAssertEqual(quote.poolId, "keep")
        XCTAssertNil(quote.apy)
    }

    func testEmptyApySelectionNeverIncludesUnrequestedQuotes() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.apy = .success([PoolApyInfo(poolId: "other", apy: 90)])
        let values = await fixture.collect(try await fixture.service.subscribePoolsAPY(poolIds: []))
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.first?.count, 0)
    }

    func testApyReadFailurePropagates() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.apy = .failure(fixture.error)
        await fixture.expectFailure { try await fixture.service.subscribePoolsAPY(poolIds: ["pool"]) }
    }
}
