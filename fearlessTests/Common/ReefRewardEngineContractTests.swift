import BigInt
import XCTest
@testable import fearless

final class ReefRewardEngineContractTests: XCTestCase {
    func testEmptyValidatorsHaveFiniteZeroAverageAndMaximum() throws {
        let engine = try RewardEngineFixture.reef(validators: [])
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .year),
            0
        )
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 1, isCompound: true, period: .year),
            0
        )
    }

    func testZeroAmountDoesNotProduceAnUndefinedEstimate() throws {
        RewardEngineFixture.assertRate(try RewardEngineFixture.reef().calculateEarnings(
            amount: 0, validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0)
    }

    func testZeroStakeDoesNotProduceAnUndefinedEstimate() throws {
        let engine = try RewardEngineFixture.reef(validators: [RewardEngineFixture.validator(stake: 0)])
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0)
    }

    func testZeroRewardPointsDoesNotProduceAnUndefinedEstimate() throws {
        let points = try RewardEngineFixture.history(points: RewardEngineFixture.points(
            total: 0,
            firstPoints: 0,
            secondPoints: 0
        ))
        let engine = try RewardEngineFixture.reef(points: points)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0)
    }

    func testUnknownValidatorThrowsItsIdentity() throws {
        let unknown = Data(repeating: 9, count: 32)
        XCTAssertThrowsError(try RewardEngineFixture.reef().calculateValidatorReturn(
            validatorAccountId: unknown, isCompound: false, period: .day
        )) { error in
            guard case let ReefRewardCalculatorEngineError.validatorNotFound(actual) = error else {
                return XCTFail("Wrong error: \(error)")
            }
            XCTAssertEqual(actual, unknown)
        }
    }

    func testMissingRewardHistoryThrowsNoData() throws {
        let engine = try RewardEngineFixture.reef(points: [:], rewards: [:])
        XCTAssertThrowsError(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        )) { error in
            guard case ReefRewardCalculatorEngineError.noData = error
            else { return XCTFail("Wrong error") }
        }
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .day),
            0
        )
    }

    func testDailyRateUsesValidatorParticipationStakeAndCommission() throws {
        let engine = try RewardEngineFixture.reef()
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0.01)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.second, isCompound: false, period: .day
        ), 0.028)
    }

    func testExplicitSelectionAndUnspecifiedMaximumRemainDistinct() throws {
        let engine = try RewardEngineFixture.reef()
        RewardEngineFixture.assertRate(engine.calculatorReturn(
            isCompound: false,
            period: .day,
            type: .max(RewardEngineFixture.first)
        ), 0.01)
        RewardEngineFixture.assertRate(
            engine.calculatorReturn(isCompound: false, period: .day, type: .max()),
            0.028
        )
        RewardEngineFixture.assertRate(
            engine.calculatorReturn(isCompound: false, period: .day, type: .avg),
            0.019
        )
    }

    func testUnknownExplicitSelectionReturnsZero() throws {
        RewardEngineFixture.assertRate(try RewardEngineFixture.reef().calculatorReturn(
            isCompound: false, period: .day, type: .max(Data(repeating: 9, count: 32))
        ), 0)
    }

    func testLatestIncompleteEraIsExcluded() throws {
        var rewards = RewardEngineFixture.rewards
        rewards[15] = 100_000
        let engine = try RewardEngineFixture.reef(rewards: rewards)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0.01)
    }

    func testPeriodsScaleSimpleReturnWithoutRoundingSmallRates() throws {
        let engine = try RewardEngineFixture.reef()
        for (period, days) in [
            (CalculationPeriod.day, 1.0),
            (.month, 30),
            (.year, 365),
            (.custom(days: 7), 7)
        ] {
            RewardEngineFixture.assertRate(
                try engine.calculateValidatorReturn(
                    validatorAccountId: RewardEngineFixture.first, isCompound: false, period: period
                ),
                0.01 * days
            )
        }
    }

    func testCompoundRateMatchesDailyReinvestment() throws {
        RewardEngineFixture.assertRate(
            try RewardEngineFixture.reef().calculateValidatorReturn(
                validatorAccountId: RewardEngineFixture.first, isCompound: true, period: .month
            ),
            pow(1.01, 30) - 1
        )
    }

    func testFullCommissionReturnsZeroAndZeroStakeValidatorsDoNotAffectAverage() throws {
        let engine = try RewardEngineFixture.reef(validators: [
            RewardEngineFixture.validator(commission: 1_000_000_000),
            RewardEngineFixture.validator(RewardEngineFixture.second, stake: 0)
        ])
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .day),
            0
        )
    }

    func testLocalizedTitlesAndRewardRate() throws {
        let engine = try RewardEngineFixture.reef()
        XCTAssertEqual(engine.rewardAssetRate, 1)
        XCTAssertFalse(engine.avgEarningTitle(locale: Locale(identifier: "en")).isEmpty)
        XCTAssertFalse(engine.maxEarningsTitle(locale: Locale(identifier: "de")).isEmpty)
    }
}
