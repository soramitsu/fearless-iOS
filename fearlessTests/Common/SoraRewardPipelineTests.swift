import BigInt
import XCTest
@testable import fearless

final class SoraRewardPipelineTests: XCTestCase {
    func testInitialPipelineUsesQuoteStorageAndValidatorSnapshot() throws {
        let fixture = try SoraRewardPipelineFixture()
        let calculator = try fixture.calculator(start: { fixture.service.setup() })
        XCTAssertTrue(calculator is SoraRewardCalculatorEngine)
        fixture.assertAverage(calculator)
        XCTAssertEqual(
            Set(fixture.performer.received.map(\.item)),
            ["ErasTotalStake", "ErasRewardPoints", "ErasValidatorReward"]
        )
        XCTAssertTrue(fixture.performer.received.allSatisfy { $0.chainId == fixture.asset.chain.chainId })
    }

    func testQuoteRequestsExactAssetsOneTokenAndDesiredInput() throws {
        let fixture = try SoraRewardPipelineFixture()
        _ = try fixture.calculator(start: { fixture.service.setup() })
        let request = try XCTUnwrap(fixture.quotes.received.first)
        XCTAssertEqual(request.dexId, 0)
        XCTAssertEqual(request.params.fromAssetId, "xor")
        XCTAssertEqual(request.params.toAssetId, "val")
        XCTAssertEqual(request.params.amount, "1000000000000000000")
        XCTAssertEqual(request.params.swapVariant, .desiredInput)
    }

    func testQuoteInputRespectsTwoDecimalAssetPrecision() throws {
        let fixture = try SoraRewardPipelineFixture(precision: 2)
        let calculator = try fixture.calculator(start: { fixture.service.setup() })
        XCTAssertEqual(fixture.quotes.received.first?.params.amount, "100")
        fixture.assertAverage(calculator)
    }

    func testRewardPrecisionIsIndependentOfStakingAssetPrecision() throws {
        let fixture = try SoraRewardPipelineFixture(precision: 18, rewardPrecision: 2)
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }))
    }

    func testMaximumAndSelectedValidatorUseIndependentRates() throws {
        let fixture = try SoraRewardPipelineFixture()
        let calculator = try fixture.calculator(start: { fixture.service.setup() })
        RewardEngineFixture.assertRate(
            calculator.calculateMaxEarnings(amount: 100, isCompound: false, period: .day),
            0.014
        )
        RewardEngineFixture.assertRate(
            calculator
                .calculatorReturn(isCompound: false, period: .day, type: .max(RewardEngineFixture.first)),
            0.005
        )
    }

    func testBestOfMultipleDexQuotesDefinesRewardConversion() throws {
        let fixture = try SoraRewardPipelineFixture(dexIds: [0, 1])
        fixture.quotes
            .responses[1] = .success(SwapValues(dexId: nil, amount: "4000000000000000000", rewards: []))
        let calculator = try fixture.calculator(start: { fixture.service.setup() })
        fixture.assertAverage(calculator, 0.00475)
        XCTAssertEqual(Set(fixture.quotes.received.map(\.dexId)), [0, 1])
    }

    func testOneFailedDexStillUsesSuccessfulQuote() throws {
        let fixture = try SoraRewardPipelineFixture(dexIds: [0, 1])
        fixture.quotes.responses[1] = .failure(fixture.failure)
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }))
    }

    func testMalformedDexQuoteDoesNotDiscardOtherValidQuote() throws {
        let fixture = try SoraRewardPipelineFixture(dexIds: [0, 1])
        fixture.quotes.responses[1] = .success(SwapValues(dexId: nil, amount: "not-an-amount", rewards: []))
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }))
    }

    func testLaterCallerReceivesRetainedSnapshotWithoutAnotherQuote() throws {
        let fixture = try SoraRewardPipelineFixture()
        _ = try fixture.calculator(start: { fixture.service.setup() })
        fixture.assertAverage(try fixture.calculator())
        XCTAssertEqual(fixture.quotes.received.count, 1)
        XCTAssertEqual(fixture.performer.received.count, 3)
    }

    func testRepeatedSetupDoesNotDuplicateDependencyInitialization() throws {
        let fixture = try SoraRewardPipelineFixture()
        _ = try fixture.calculator(start: { fixture.service.setup() })
        fixture.service.setup(); fixture.service.setup()
        XCTAssertEqual(fixture.era.setups, 1)
    }

    func testEmptyValidatorSnapshotProducesFiniteZero() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.era.validators = []
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }), 0)
    }

    func testMissingTotalStakeDoesNotHideUsableRewardPoints() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.performer.responses["ErasTotalStake"] = nil
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }))
    }

    func testMissingRewardPointsProducesFiniteZero() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.performer.responses["ErasRewardPoints"] = nil
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }), 0)
    }

    func testMissingValidatorRewardsProducesFiniteZero() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.performer.responses["ErasValidatorReward"] = nil
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }), 0)
    }

    func testLatestIncompleteEraIsExcludedFromEstimate() throws {
        let fixture = try SoraRewardPipelineFixture()
        try fixture.performer.set(
            "ErasValidatorReward",
            value: ["1": "10000000000000000000", "2": "999990000000000000000000"]
        )
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }))
    }

    func testMalformedEraKeysDoNotReplaceValidRewardHistory() throws {
        let fixture = try SoraRewardPipelineFixture()
        try fixture.performer.set(
            "ErasValidatorReward",
            value: [
                "1": "10000000000000000000",
                "2": "10000000000000000000",
                "-1": "999999999999999999999999",
                "invalid": "999999999999999999999999"
            ]
        )
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }))
    }

    func testEraDurationControlsDailyRewardFrequency() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.duration.duration = 43200
        fixture.assertAverage(try fixture.calculator(start: { fixture.service.setup() }), 0.019)
    }
}
