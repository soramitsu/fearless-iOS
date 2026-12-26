import BigInt
import XCTest
@testable import fearless

final class SoraRewardEngineContractTests: XCTestCase {
    func testEmptyValidatorsHaveFiniteZeroAverageAndMaximum() throws {
        let engine = try RewardEngineFixture.sora(validators: [])
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .day),
            0
        )
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 1, isCompound: false, period: .day),
            0
        )
    }

    func testZeroValidatorStakeProducesNoEstimate() throws {
        let engine = try RewardEngineFixture.sora(validators: [RewardEngineFixture.validator(stake: 0)])
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0)
    }

    func testZeroRewardPointsProducesNoEstimate() throws {
        let points = try RewardEngineFixture.history(points: RewardEngineFixture.points(
            total: 0,
            firstPoints: 0,
            secondPoints: 0
        ))
        let engine = try RewardEngineFixture.sora(points: points)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0)
    }

    func testZeroRewardAssetPriceProducesNoUndefinedEstimate() throws {
        let engine = try RewardEngineFixture.sora(rate: 0)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0)
    }

    func testZeroEraDurationProducesNoUndefinedEstimate() throws {
        let engine = try RewardEngineFixture.sora(duration: 0)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0)
    }

    func testOnlyCurrentEraReportsMissingRewardHistory() throws {
        let engine = try RewardEngineFixture.sora(points: [1: RewardEngineFixture.points()], rewards: [1: 10])
        XCTAssertThrowsError(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        )) { error in
            guard case RewardCalculatorEngineError.missingRewardHistory = error else {
                return XCTFail("Unexpected reward history error: \(error)")
            }
        }
    }

    func testDailyRatesConvertRewardAssetPriceAndCommissionOnce() throws {
        let engine = try RewardEngineFixture.sora()
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0.01)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.second, isCompound: false, period: .day
        ), 0.028)
    }

    func testLatestIncompleteEraCannotInflatePayoutEstimate() throws {
        var rewards = RewardEngineFixture.rewards
        rewards[15] = 100_000
        let engine = try RewardEngineFixture.sora(rewards: rewards)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0.01)
    }

    func testAveragingSmallPayoutsPreservesFractionalPlanks() throws {
        var rewards = RewardEngineFixture.rewards.mapValues { _ in BigUInt.zero }
        rewards[1] = 1
        let points = try RewardEngineFixture.history(points: RewardEngineFixture.points(
            firstPoints: 100,
            secondPoints: 0
        ))
        let engine = try RewardEngineFixture.sora(
            validators: [RewardEngineFixture.validator(stake: 1)],
            points: points,
            rewards: rewards,
            duration: 86400,
            rate: 1
        )
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 1.0 / 14)
    }

    func testExplicitSelectionAndGlobalMaximumRemainDistinct() throws {
        let engine = try RewardEngineFixture.sora()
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

    func testUnknownValidatorThrowsAndUnknownSelectionReturnsZero() throws {
        let unknown = Data(repeating: 9, count: 32)
        let engine = try RewardEngineFixture.sora()
        XCTAssertThrowsError(try engine.calculateValidatorReturn(
            validatorAccountId: unknown,
            isCompound: false,
            period: .day
        ))
        RewardEngineFixture.assertRate(
            engine.calculatorReturn(isCompound: false, period: .day, type: .max(unknown)),
            0
        )
    }

    func testSimpleReturnScalesAcrossAllPeriods() throws {
        let engine = try RewardEngineFixture.sora()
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

    func testFullCommissionProducesZeroIncome() throws {
        let engine = try RewardEngineFixture
            .sora(validators: [RewardEngineFixture.validator(commission: 1_000_000_000)])
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .year
        ), 0)
    }

    func testLocalizedTitlesAndRetainedRewardRate() throws {
        let engine = try RewardEngineFixture.sora()
        XCTAssertEqual(engine.rewardAssetRate, 2)
        XCTAssertFalse(engine.avgEarningTitle(locale: Locale(identifier: "en")).isEmpty)
        XCTAssertFalse(engine.maxEarningsTitle(locale: Locale(identifier: "de")).isEmpty)
    }
}

final class SoraEmptyRewardHistoryTests: XCTestCase {
    func testEmptyRewardHistoryReportsMissingRewardHistory() throws {
        let engine = try RewardEngineFixture.sora(points: [:], rewards: [:])
        XCTAssertThrowsError(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        )) { error in
            guard case RewardCalculatorEngineError.missingRewardHistory = error else {
                return XCTFail("Unexpected reward history error: \(error)")
            }
        }
    }
}

final class SoraLargeRewardHistoryTests: XCTestCase {
    func testLargeHistoricalRewardPointsDoNotOverflow() throws {
        let points = try RewardEngineFixture.history(points: RewardEngineFixture.points(
            total: UInt32.max, firstPoints: UInt32.max, secondPoints: 0
        ))
        let engine = try RewardEngineFixture.sora(points: points)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 1.0 / 30)
    }
}
