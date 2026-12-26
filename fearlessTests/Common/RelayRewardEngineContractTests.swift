import BigInt
import XCTest
@testable import fearless

final class RelayRewardEngineContractTests: XCTestCase {
    func testEmptyValidatorsHaveZeroAverageAndMaximumReturn() {
        let engine = RewardEngineFixture.relay(validators: [])
        for compound in [false, true] {
            RewardEngineFixture.assertRate(
                engine.calculateAvgEarnings(amount: 1, isCompound: compound, period: .year),
                0
            )
            RewardEngineFixture.assertRate(
                engine.calculateMaxEarnings(amount: 1, isCompound: compound, period: .year),
                0
            )
        }
    }

    func testEmptyValidatorsHaveFiniteCalculatorReturns() {
        let engine = RewardEngineFixture.relay(validators: [])
        for type in [RewardReturnType.avg, .max()] {
            RewardEngineFixture.assertRate(
                engine.calculatorReturn(isCompound: false, period: .year, type: type),
                0
            )
        }
    }

    func testZeroIssuanceCannotProduceUndefinedRewards() {
        let engine = RewardEngineFixture.relay(issuance: 0)
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .year),
            0
        )
    }

    func testZeroValidatorStakeCannotProduceUndefinedRewards() throws {
        let engine = RewardEngineFixture.relay(validators: [RewardEngineFixture.validator(stake: 0)])
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .year
        ), 0)
    }

    func testUnknownValidatorThrowsItsIdentity() {
        let unknown = Data(repeating: 9, count: 32)
        XCTAssertThrowsError(try RewardEngineFixture.relay().calculateValidatorReturn(
            validatorAccountId: unknown, isCompound: false, period: .day
        )) { error in
            guard case let RewardCalculatorEngineError.unexpectedValidator(actual) = error else {
                return XCTFail("Wrong error: \(error)")
            }
            XCTAssertEqual(actual, unknown)
        }
    }

    func testAnnualIndividualRateUsesFullNetworkStakeAndCommission() throws {
        let engine = RewardEngineFixture.relay()
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .year
        ), 0.125)
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.second, isCompound: false, period: .year
        ), 0.15)
    }

    func testExplicitValidatorReturnDoesNotUseAnotherMaximum() {
        RewardEngineFixture.assertRate(RewardEngineFixture.relay().calculatorReturn(
            isCompound: false, period: .year, type: .max(RewardEngineFixture.first)
        ), 0.125)
    }

    func testUnknownExplicitValidatorDoesNotReturnUnrelatedMaximum() {
        RewardEngineFixture.assertRate(RewardEngineFixture.relay().calculatorReturn(
            isCompound: false, period: .year, type: .max(Data(repeating: 9, count: 32))
        ), 0)
    }

    func testUnspecifiedMaximumChoosesTheBestNetReturn() {
        RewardEngineFixture.assertRate(RewardEngineFixture.relay().calculatorReturn(
            isCompound: false, period: .year, type: .max()
        ), 0.15)
    }

    func testSimplePeriodsAndAmountScaleIndependently() {
        let engine = RewardEngineFixture.relay()
        for (period, days) in [
            (CalculationPeriod.day, 1.0),
            (.month, 30),
            (.year, 365),
            (.custom(days: 7), 7)
        ] {
            RewardEngineFixture.assertRate(
                engine.calculateAvgEarnings(amount: 3, isCompound: false, period: period),
                3 * 0.135 * days / 365
            )
        }
    }

    func testAverageCalculatorReturnHonorsCompounding() {
        let engine = RewardEngineFixture.relay()
        RewardEngineFixture.assertRate(
            engine.calculatorReturn(isCompound: true, period: .year, type: .avg),
            pow(1 + 0.135 / 730, 730) - 1
        )
    }

    func testMaximumCompoundsAtEraFrequency() {
        RewardEngineFixture.assertRate(RewardEngineFixture.relay().calculateMaxEarnings(
            amount: 2, isCompound: true, period: .month
        ), 2 * (pow(1 + 0.15 / 730, 60) - 1))
    }

    func testZeroDaysProduceNoEarnings() {
        let engine = RewardEngineFixture.relay()
        for compound in [false, true] {
            RewardEngineFixture.assertRate(
                engine.calculateAvgEarnings(amount: 10, isCompound: compound, period: .custom(days: 0)),
                0
            )
        }
    }

    func testFullCommissionCannotGenerateValidatorIncome() throws {
        let engine = RewardEngineFixture
            .relay(validators: [RewardEngineFixture.validator(commission: 1_000_000_000)])
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: true, period: .year
        ), 0)
    }

    func testAverageIsZeroWhenEveryValidatorTakesFullCommission() {
        let engine = RewardEngineFixture
            .relay(validators: [RewardEngineFixture.validator(commission: 1_000_000_000)])
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .year),
            0
        )
        RewardEngineFixture.assertRate(
            engine.calculatorReturn(isCompound: true, period: .year, type: .avg),
            0
        )
    }

    func testAboveIdealStakeUsesDecayingInflation() {
        let engine = RewardEngineFixture.relay(validators: [RewardEngineFixture.validator(stake: 800)])
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .year),
            (0.025 + 0.075 * 0.5) / 0.8
        )
    }

    func testLocalizedTitlesAndDefaultRewardRate() {
        let engine = RewardEngineFixture.relay()
        XCTAssertEqual(engine.rewardAssetRate, 1)
        XCTAssertFalse(engine.avgEarningTitle(locale: Locale(identifier: "en")).isEmpty)
        XCTAssertNotEqual(
            engine.maxEarningsTitle(locale: Locale(identifier: "en")),
            engine.maxEarningsTitle(locale: Locale(identifier: "ru"))
        )
    }
}
