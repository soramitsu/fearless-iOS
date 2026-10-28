import BigInt
import XCTest
@testable import fearless

final class ParachainRewardEngineContractTests: XCTestCase {
    func testZeroNetworkStakeProducesFiniteZeroRates() throws {
        let engine = RewardEngineFixture.parachain(staked: 0)
        RewardEngineFixture.assertRate(
            engine.calculateAvgEarnings(amount: 1, isCompound: false, period: .year),
            0
        )
        RewardEngineFixture.assertRate(try engine.calculateValidatorReturn(
            validatorAccountId: RewardEngineFixture.first, isCompound: false, period: .year
        ), 0)
    }

    func testZeroIssuanceProducesZeroNetworkReturn() {
        RewardEngineFixture.assertRate(RewardEngineFixture.parachain(issuance: 0).calculateAvgEarnings(
            amount: 1, isCompound: false, period: .year
        ), 0)
    }

    func testNetworkAverageUsesAnnualInflationAndTotalStake() {
        RewardEngineFixture.assertRate(RewardEngineFixture.parachain().calculateAvgEarnings(
            amount: 1, isCompound: false, period: .year
        ), 0.05)
    }

    func testNetworkAverageScalesAcrossAllPeriods() {
        let engine = RewardEngineFixture.parachain()
        for (period, days) in [
            (CalculationPeriod.day, 1.0),
            (.month, 30),
            (.year, 365),
            (.custom(days: 7), 7)
        ] {
            RewardEngineFixture.assertRate(
                engine.calculateAvgEarnings(amount: 1, isCompound: false, period: period),
                0.05 * days / 365
            )
        }
    }

    func testMaximumUsesCollatorAprAsPercentage() {
        RewardEngineFixture.assertRate(RewardEngineFixture.parachain().calculateMaxEarnings(
            amount: 1, isCompound: false, period: .year
        ), 0.08)
    }

    func testNoCollatorsHasNoMaximumReturn() {
        RewardEngineFixture.assertRate(RewardEngineFixture.parachain(collators: []).calculateMaxEarnings(
            amount: 1, isCompound: false, period: .year
        ), 0)
    }

    func testMaximumCalculatorReturnUsesMaximumInsteadOfNetworkAverage() {
        RewardEngineFixture.assertRate(RewardEngineFixture.parachain().calculatorReturn(
            isCompound: false, period: .year, type: .max()
        ), 0.08)
    }

    func testSpecificCollatorReturnUsesItsOwnApr() {
        RewardEngineFixture.assertRate(RewardEngineFixture.parachain().calculatorReturn(
            isCompound: false, period: .year, type: .max(RewardEngineFixture.first)
        ), 0.04)
    }

    func testUnknownSpecificCollatorHasNoEstimate() {
        RewardEngineFixture.assertRate(RewardEngineFixture.parachain().calculatorReturn(
            isCompound: false, period: .year, type: .max(Data(repeating: 9, count: 32))
        ), 0)
    }

    func testAverageCalculatorReturnUsesTheNetworkAverage() {
        RewardEngineFixture.assertRate(RewardEngineFixture.parachain().calculatorReturn(
            isCompound: false, period: .year, type: .avg
        ), 0.05)
    }

    func testMissingCollatorAprDoesNotInventMaximumIncome() {
        let collator = ParachainStakingCandidateInfo(
            address: "missing",
            owner: RewardEngineFixture.first,
            amount: .init(value: 100),
            metadata: nil,
            identity: nil,
            subqueryData: nil
        )
        RewardEngineFixture.assertRate(
            RewardEngineFixture.parachain(collators: [collator]).calculateMaxEarnings(
                amount: 1, isCompound: false, period: .year
            ),
            0
        )
    }

    func testLocalizedTitlesAndRewardRate() {
        let engine = RewardEngineFixture.parachain()
        XCTAssertEqual(engine.rewardAssetRate, 1)
        XCTAssertFalse(engine.avgEarningTitle(locale: Locale(identifier: "en")).isEmpty)
        XCTAssertFalse(engine.maxEarningsTitle(locale: Locale(identifier: "de")).isEmpty)
    }
}
