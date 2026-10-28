@testable import fearless
import SSFModels
import SSFPools
@testable import SSFPolkaswap
import XCTest

final class LiquidityModelFactoryTests: XCTestCase {
    func testPoolValuationUsesBothIndependentAssetPrecisions() throws {
        let fixture = try LiquidityRemoveFixture()
        XCTAssertEqual(value(fixture), 800)
    }

    func testAccountPoolValuationUsesTheSameReserveUnits() throws {
        let fixture = try LiquidityRemoveFixture()
        let value = LiquidityPoolsModelFactoryDefault().buildReserves(
            accountPool: fixture.pool(), chain: fixture.data.chain, reservesInfo: fixture.reserves(),
            baseAssetPrice: price("2"), targetAssetPrice: price("3")
        )
        XCTAssertEqual(value, 800)
    }

    func testMissingReservesDoesNotInventAValue() throws {
        let fixture = try LiquidityRemoveFixture()
        let value = LiquidityPoolsModelFactoryDefault().buildReserves(
            pool: fixture.pair, chain: fixture.data.chain, reservesInfo: nil,
            baseAssetPrice: price("2"), targetAssetPrice: price("3")
        )
        XCTAssertNil(value)
    }

    func testMissingBasePriceDoesNotValueOnlyHalfThePool() throws {
        let fixture = try LiquidityRemoveFixture()
        let value = LiquidityPoolsModelFactoryDefault().buildReserves(
            pool: fixture.pair, chain: fixture.data.chain, reservesInfo: fixture.reserves(),
            baseAssetPrice: nil, targetAssetPrice: price("3")
        )
        XCTAssertNil(value)
    }

    func testMissingTargetPriceDoesNotValueOnlyHalfThePool() throws {
        let fixture = try LiquidityRemoveFixture()
        let value = LiquidityPoolsModelFactoryDefault().buildReserves(
            pool: fixture.pair, chain: fixture.data.chain, reservesInfo: fixture.reserves(),
            baseAssetPrice: price("2"), targetAssetPrice: nil
        )
        XCTAssertNil(value)
    }

    func testMalformedBasePriceIsUnavailable() throws {
        let fixture = try LiquidityRemoveFixture()
        XCTAssertNil(value(fixture, base: "invalid"))
    }

    func testMalformedTargetPriceIsUnavailable() throws {
        let fixture = try LiquidityRemoveFixture()
        XCTAssertNil(value(fixture, target: "invalid"))
    }

    func testZeroReservesAreValuedAsZero() throws {
        let fixture = try LiquidityRemoveFixture()
        let value = LiquidityPoolsModelFactoryDefault().buildReserves(
            pool: fixture.pair, chain: fixture.data.chain, reservesInfo: fixture.reserves(base: 0, target: 0),
            baseAssetPrice: price("2"), targetAssetPrice: price("3")
        )
        XCTAssertEqual(value, 0)
    }

    func testMissingBaseAssetCannotGuessItsPrecision() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.data.chain.assets = Set(fixture.data.chain.assets.filter { $0.id != "aaa" })
        XCTAssertNil(value(fixture))
    }

    func testMissingTargetAssetCannotGuessItsPrecision() throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.data.chain.assets = Set(fixture.data.chain.assets.filter { $0.id != "bbb" })
        XCTAssertNil(value(fixture))
    }

    func testFractionalPricesKeepExactDecimalValuation() throws {
        let fixture = try LiquidityRemoveFixture()
        XCTAssertEqual(value(fixture, base: "0.000001", target: "0.000002"), Decimal(string: "0.0005"))
    }

    func testAccountPoolNavigationMappingPreservesPairMetadata() throws {
        let fixture = try LiquidityRemoveFixture()
        let pool = fixture.pool()
        let pair = pool.liquidityPair
        XCTAssertEqual(pair.pairId, pool.poolId)
        XCTAssertEqual(pair.chainId, pool.chainId)
        XCTAssertEqual(pair.baseAssetId, pool.baseAssetId)
        XCTAssertEqual(pair.targetAssetId, pool.targetAssetId)
        XCTAssertEqual(pair.apy, pool.apy)
        XCTAssertEqual(pair.reservesId, pool.reservesId)
        XCTAssertNil(pair.reserves)
        XCTAssertEqual(pair.dexId, "0")
    }

    private func value(
        _ fixture: LiquidityRemoveFixture,
        base: String = "2",
        target: String = "3"
    ) -> Decimal? {
        LiquidityPoolsModelFactoryDefault().buildReserves(
            pool: fixture.pair, chain: fixture.data.chain, reservesInfo: fixture.reserves(),
            baseAssetPrice: price(base), targetAssetPrice: price(target)
        )
    }

    private func price(_ value: String) -> PriceData {
        PriceData(currencyId: "usd", priceId: "test", price: value, fiatDayChange: nil, coingeckoPriceId: nil)
    }
}
