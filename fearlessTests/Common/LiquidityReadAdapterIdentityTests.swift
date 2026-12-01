import SSFPools
@testable import SSFPolkaswap
@testable import fearless
import XCTest

final class LiquidityReadAdapterIdentityTests: XCTestCase {
    func testPairLookupMatchesCaseWithoutReversingAssets() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.available = .success([
            fixture.pool(base: "bbb", target: "aaa", id: "reverse"),
            fixture.pool(base: "AAA", target: "BBB", id: "exact")
        ])
        let values = await fixture.collect(try await fixture.service.subscribeLiquidityPool(assetIdPair: fixture.pair))
        let pool = try XCTUnwrap(values.first?.value ?? nil)
        XCTAssertEqual(pool.pairId, "exact")
        XCTAssertEqual(values.count, 1)
    }

    func testMissingPairEmitsNilAndFinishes() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.available = .success([fixture.pool(base: "bbb", target: "aaa")])
        let values = await fixture.collect(try await fixture.service.subscribeLiquidityPool(assetIdPair: fixture.pair))
        XCTAssertEqual(values.count, 1)
        XCTAssertNil(values.first?.value ?? nil)
    }

    func testDuplicateMatchingPairsFailClosedAsUnavailable() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.available = .success([fixture.pool(id: "one"), fixture.pool(id: "two")])
        let values = await fixture.collect(try await fixture.service.subscribeLiquidityPool(assetIdPair: fixture.pair))
        XCTAssertEqual(values.count, 1)
        XCTAssertNil(values.first?.value ?? nil)
    }

    func testPairLookupPropagatesUpstreamFailure() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.available = .failure(fixture.error)
        await fixture.expectFailure { try await fixture.service.subscribeLiquidityPool(assetIdPair: fixture.pair) }
    }

    func testUserPositionUsesExactAccountAndCaseInsensitiveAssetPair() async throws {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.user = .success([
            fixture.accountPool(base: "bbb", target: "aaa", id: "reverse"),
            fixture.accountPool(base: "AAA", target: "BBB", id: "exact")
        ])
        let value = try await fixture.service.fetchUserPool(assetIdPair: fixture.pair, accountId: fixture.account)
        XCTAssertEqual(value?.poolId, "exact")
        XCTAssertEqual(fixture.upstream.requestedAccounts, [fixture.account])
    }

    func testMissingUserPositionReturnsNil() async throws {
        let fixture = LiquidityReadAdapterFixture()
        let value = try await fixture.service.fetchUserPool(assetIdPair: fixture.pair, accountId: fixture.account)
        XCTAssertNil(value)
    }

    func testDuplicateUserPositionsThrowInsteadOfPickingAnArbitraryPosition() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.user = .success([fixture.accountPool(id: "one"), fixture.accountPool(id: "two")])
        do {
            _ = try await fixture.service.fetchUserPool(assetIdPair: fixture.pair, accountId: fixture.account)
            XCTFail("Ambiguous positions must not be selected")
        } catch {
            XCTAssertTrue(error is PoolsOperationServiceError)
        }
    }

    func testUserPositionFailurePropagates() async {
        let fixture = LiquidityReadAdapterFixture()
        fixture.upstream.user = .failure(fixture.error)
        await fixture.expectFailure {
            try await fixture.service.fetchUserPool(assetIdPair: fixture.pair, accountId: fixture.account)
        }
    }
}
