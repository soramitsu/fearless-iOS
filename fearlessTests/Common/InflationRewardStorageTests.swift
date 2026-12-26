import XCTest
@testable import fearless

final class InflationRewardStorageTests: XCTestCase {
    func testStoredScaleIssuanceBuildsCalculatorWithCorrectInflation() throws {
        let fixture = try InflationStorageFixture(); try fixture.storeIssuance("1000")
        fixture.service.setup()
        let engine = try fixture.calculator()
        XCTAssertTrue(engine is RewardCalculatorEngine)
        RewardEngineFixture.assertRate(fixture.earnings(engine), 13.5)
        XCTAssertEqual(fixture.provider.storageKeys, [fixture.key])
    }

    func testLowerStakeRatioUsesCurrentTotalIssuance() throws {
        let fixture = try InflationStorageFixture(); try fixture.storeIssuance("2000")
        fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 18)
    }

    func testAboveIdealStakeRatioUsesDecodedIssuance() throws {
        let fixture = try InflationStorageFixture(); try fixture.storeIssuance("500")
        fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 2.4609375)
    }

    func testZeroIssuanceProducesFiniteZeroEarnings() throws {
        let fixture = try InflationStorageFixture(); try fixture.storeIssuance("0")
        fixture.service.setup()
        XCTAssertEqual(fixture.earnings(try fixture.calculator()), 0)
    }

    func testEmptyValidatorSnapshotProducesFiniteZeroEarnings() throws {
        let fixture = try InflationStorageFixture(); fixture.era.validators = []
        try fixture.storeIssuance("1000"); fixture.service.setup()
        XCTAssertEqual(fixture.earnings(try fixture.calculator()), 0)
    }

    func testPrecisionAppliesConsistentlyToIssuanceAndStake() throws {
        let fixture = try InflationStorageFixture(precision: 2); try fixture.storeIssuance("1000")
        fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 13.5)
    }

    func testPendingCalculatorCompletesAfterSubscriptionStarts() throws {
        let fixture = try InflationStorageFixture(); try fixture.storeIssuance("1000")
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        RewardEngineFixture.assertRate(fixture.earnings(engine), 13.5)
    }

    func testCachedIssuanceServesLaterCalculatorWithoutResubscribing() throws {
        let fixture = try InflationStorageFixture(); try fixture.storeIssuance("1000")
        fixture.service.setup()
        _ = try fixture.calculator()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 13.5)
        XCTAssertEqual(fixture.provider.storageKeys.count, 1)
    }
}
