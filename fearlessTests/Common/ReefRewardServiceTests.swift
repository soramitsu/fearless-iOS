import XCTest
@testable import fearless

final class ReefRewardServiceTests: XCTestCase {
    func testPendingCalculatorUsesRealPrefixResultsAndValidatorSnapshot() throws {
        let fixture = try ReefRewardServiceFixture()
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        XCTAssertTrue(engine is ReefRewardCalculatorEngine)
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day),
            0.019
        )
        XCTAssertEqual(
            Set(fixture.performer.received.map(\.item)),
            ["ErasTotalStake", "ErasRewardPoints", "ErasValidatorReward"]
        )
        XCTAssertTrue(
            fixture.performer.received
                .allSatisfy { $0.chainId == RewardEngineFixture.asset.chain.chainId }
        )
    }

    func testCompletedInitialFetchServesLaterCalculatorFromSnapshot() throws {
        let fixture = try ReefRewardServiceFixture()
        _ = try fixture.calculator(start: { fixture.service.setup() })
        let engine = try fixture.calculator()
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day),
            0.019
        )
        XCTAssertEqual(fixture.performer.received.count, 3)
    }

    func testRepeatedSetupDoesNotRefetchOrInitializeValidatorDependency() throws {
        let fixture = try ReefRewardServiceFixture()
        _ = try fixture.calculator(start: { fixture.service.setup() })
        fixture.service.setup(); fixture.service.setup()
        XCTAssertEqual(fixture.era.setups, 1)
        XCTAssertEqual(fixture.performer.received.count, 3)
    }

    func testMaximumUsesBestValidatorAfterRealPipeline() throws {
        let fixture = try ReefRewardServiceFixture()
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 100, isCompound: false, period: .day),
            0.028
        )
    }

    func testExplicitValidatorSelectionDoesNotUseOtherValidatorMaximum() throws {
        let fixture = try ReefRewardServiceFixture()
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        RewardEngineFixture.assertRate(
            engine.calculatorReturn(isCompound: false, period: .day, type: .max(RewardEngineFixture.first)),
            0.01
        )
    }

    func testLatestIncompleteRewardIsExcluded() throws {
        let fixture = try ReefRewardServiceFixture()
        try fixture.performer.set("ErasValidatorReward", value: ["1": "10", "2": "99999"])
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day),
            0.019
        )
    }

    func testEmptyValidatorSnapshotProducesZero() throws {
        let fixture = try ReefRewardServiceFixture(); fixture.era.validators = []
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        XCTAssertEqual(engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day), 0)
    }

    func testErasTotalStakeMissingResponseStillCompletesCalculator() throws {
        let fixture = try ReefRewardServiceFixture(); fixture.performer.responses["ErasTotalStake"] = nil
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        XCTAssertTrue(engine is ReefRewardCalculatorEngine)
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day),
            0.019
        )
    }

    func testErasTotalStakeFailureCompletesWithOriginalError() throws {
        let fixture = try ReefRewardServiceFixture(); fixture.performer.failures["ErasTotalStake"] = fixture
            .failure
        fixture.assertFailure(start: { fixture.service.setup() }, expected: fixture.failure)
    }

    func testErasRewardPointsMissingResponseStillCompletesCalculator() throws {
        let fixture = try ReefRewardServiceFixture(); fixture.performer.responses["ErasRewardPoints"] = nil
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        XCTAssertTrue(engine is ReefRewardCalculatorEngine)
        XCTAssertEqual(engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day), 0)
    }

    func testErasRewardPointsFailureCompletesWithOriginalError() throws {
        let fixture = try ReefRewardServiceFixture(); fixture.performer.failures["ErasRewardPoints"] = fixture
            .failure
        fixture.assertFailure(start: { fixture.service.setup() }, expected: fixture.failure)
    }

    func testErasValidatorRewardMissingResponseStillCompletesCalculator() throws {
        let fixture = try ReefRewardServiceFixture(); fixture.performer.responses["ErasValidatorReward"] = nil
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        XCTAssertTrue(engine is ReefRewardCalculatorEngine)
        XCTAssertEqual(engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day), 0)
    }

    func testErasValidatorRewardFailureCompletesWithOriginalError() throws {
        let fixture = try ReefRewardServiceFixture(); fixture.performer
            .failures["ErasValidatorReward"] = fixture.failure
        fixture.assertFailure(start: { fixture.service.setup() }, expected: fixture.failure)
    }

    func testValidatorDependencyFailureCompletesWithOriginalError() throws {
        let fixture = try ReefRewardServiceFixture(); fixture.era.failure = fixture.failure
        fixture.assertFailure(start: { fixture.service.setup() }, expected: fixture.failure)
    }

    func testInvalidEraKeysAreIgnoredWithoutReplacingValidHistory() throws {
        let fixture = try ReefRewardServiceFixture()
        try fixture.performer.set(
            "ErasValidatorReward",
            value: ["1": "10", "2": "10", "invalid": "999999", "-1": "999999"]
        )
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day),
            0.019
        )
    }

    func testZeroRewardHistoryProducesFiniteZero() throws {
        let fixture = try ReefRewardServiceFixture()
        try fixture.performer.set("ErasValidatorReward", value: ["1": "0", "2": "0"])
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        XCTAssertEqual(engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day), 0)
    }
}
