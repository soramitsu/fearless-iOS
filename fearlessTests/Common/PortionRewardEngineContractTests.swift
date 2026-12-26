import BigInt
import XCTest
@testable import fearless

final class PortionRewardEngineContractTests: XCTestCase {
    func testEmptyNetworkHasFiniteZeroAverageAndMaximum() {
        let engine = RewardEngineFixture.portion(validators: [])
        for compound in [false, true] {
            RewardEngineFixture.assertRate(
                engine.calculateAvgEarnings(amount: 1, isCompound: compound, period: .day),
                0
            )
            RewardEngineFixture.assertRate(
                engine.calculatorReturn(isCompound: compound, period: .day, type: .avg),
                0
            )
            RewardEngineFixture.assertRate(
                engine.calculatorReturn(isCompound: compound, period: .day, type: .max()),
                0
            )
        }
    }

    func testZeroStakeHasFiniteZeroReturn() throws {
        let engine = RewardEngineFixture.portion(validators: [RewardEngineFixture.validator(stake: 0)])
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 0)
    }

    func testZeroEraDurationHasFiniteZeroReturn() {
        let engine = RewardEngineFixture.portion(duration: 0)
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .day),
            0
        )
    }

    func testNegativeEraDurationCannotYieldNegativeIncome() {
        let engine = RewardEngineFixture.portion(duration: -1)
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .day),
            0
        )
    }

    func testPerEraRewardIsSharedAcrossNetworkBeforeCommission() throws {
        let engine = RewardEngineFixture.portion()
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .day
        ), 5.0 / 300)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.second, isCompound: false, period: .day
        ), 0.02)
    }

    func testExplicitValidatorSelectionDoesNotChooseAnotherMaximum() {
        RewardEngineFixture.assertRate(RewardEngineFixture.portion().calculatorReturn(
            isCompound: false, period: .day, type: .max(RewardEngineFixture.first)
        ), 5.0 / 300)
    }

    func testUnknownExplicitValidatorHasNoEstimate() {
        RewardEngineFixture.assertRate(RewardEngineFixture.portion().calculatorReturn(
            isCompound: false, period: .day, type: .max(Data(repeating: 8, count: 32))
        ), 0)
    }

    func testUnknownDirectValidatorThrowsItsIdentity() {
        let unknown = Data(repeating: 8, count: 32)
        XCTAssertThrowsError(try RewardEngineFixture.portion().calculateValidatorReturn(
            validatorAccountId: unknown, isCompound: false, period: .day
        )) { error in
            guard case let RewardCalculatorEngineError.unexpectedValidator(actual) = error else {
                return XCTFail("Wrong error: \(error)")
            }
            XCTAssertEqual(actual, unknown)
        }
    }

    func testAverageUsesCommissionAndScalesByAmountAndPeriod() {
        let engine = RewardEngineFixture.portion()
        for (period, days) in [
            (CalculationPeriod.day, 1.0),
            (.month, 30),
            (.year, 365),
            (.custom(days: 7), 7)
        ] {
            RewardEngineFixture.assertRate(
                engine.calculateAvgEarnings(amount: 2, isCompound: false, period: period),
                2 * 0.018 * days
            )
        }
    }

    func testCompoundMaximumUsesTheSpecifiedNumberOfEras() {
        RewardEngineFixture.assertRate(RewardEngineFixture.portion().calculateMaxEarnings(
            amount: 2, isCompound: true, period: .month
        ), 2 * (pow(1.02, 30) - 1))
    }

    func testAverageCalculatorCompoundsAtTheSameRateAsAverageEarnings() {
        let engine = RewardEngineFixture.portion()
        RewardEngineFixture.assertRate(
            engine.calculatorReturn(isCompound: true, period: .month, type: .avg),
            pow(1.018, 30) - 1
        )
    }

    func testZeroRewardsAndFullCommissionYieldZero() throws {
        let noRewards = RewardEngineFixture.portion(reward: 0)
        RewardEngineFixture.assertRate(
            noRewards.calculateAvgEarnings(amount: 1, isCompound: true, period: .year),
            0
        )
        let fullCommission = RewardEngineFixture
            .portion(validators: [RewardEngineFixture.validator(commission: 1_000_000_000)])
        RewardEngineFixture.assertRate(try fullCommission.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: true, period: .year
        ), 0)
    }

    func testAverageIsZeroWhenEveryValidatorTakesFullCommission() {
        let engine = RewardEngineFixture
            .portion(validators: [RewardEngineFixture.validator(commission: 1_000_000_000)])
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .day),
            0
        )
        RewardEngineFixture.assertRate(
            engine.calculatorReturn(isCompound: false, period: .day, type: .avg),
            0
        )
    }

    func testZeroDurationPeriodDoesNotAccrueRewards() {
        RewardEngineFixture.assertRate(RewardEngineFixture.portion().calculateAvgEarnings(
            amount: 1, isCompound: true, period: .custom(days: 0)
        ), 0)
    }

    func testLocalizedTitlesAndDefaultRewardRate() {
        let engine = RewardEngineFixture.portion()
        XCTAssertEqual(engine.rewardAssetRate, 1)
        XCTAssertFalse(engine.avgEarningTitle(locale: Locale(identifier: "en")).isEmpty)
        XCTAssertFalse(engine.maxEarningsTitle(locale: Locale(identifier: "de")).isEmpty)
    }
}
