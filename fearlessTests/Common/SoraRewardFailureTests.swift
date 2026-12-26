import XCTest
@testable import fearless

final class SoraRewardFailureTests: XCTestCase {
    func testMissingRewardCurrencyFinishesBeforeQuote() throws {
        let fixture = try SoraRewardPipelineFixture()
        fixture.catalog.result = .success([SendPresenterFixture.chainAsset(
            chainId: fixture.asset.chain.chainId, symbol: "VAL", precision: 18
        )])
        fixture.assertFailure()
        XCTAssertTrue(fixture.quotes.received.isEmpty)
    }

    func testCatalogFailureFinishesPendingCalculatorWithOriginalError() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.catalog.result = .failure(fixture.failure)
        fixture.assertFailure(expected: fixture.failure)
    }

    func testAbsentCatalogResultFinishesPendingCalculator() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.catalog.result = nil
        fixture.assertFailure()
    }

    func testMissingRewardAssetFinishesPendingCalculator() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.catalog.result = .success([])
        fixture.assertFailure()
    }

    func testCatalogWithOnlyUnrelatedAssetDoesNotCreateMisleadingQuote() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.catalog.result = .success([fixture.asset])
        fixture.assertFailure()
        XCTAssertTrue(fixture.quotes.received.isEmpty)
    }

    func testSettingsFailureFinishesPendingCalculatorWithOriginalError() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.settings.failure = fixture.failure
        fixture.assertFailure(expected: fixture.failure)
    }

    func testEmptySettingsFinishesPendingCalculator() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.settings.models = []
        fixture.assertFailure()
    }

    func testNoDexConfigurationFinishesPendingCalculator() throws {
        let fixture = try SoraRewardPipelineFixture(dexIds: [])
        fixture.assertFailure()
    }

    func testAllQuotesFailFinishesPendingCalculatorWithOriginalError() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.quotes.responses[0] = .failure(fixture.failure)
        fixture.assertFailure(expected: fixture.failure)
    }

    func testMalformedQuoteAmountFinishesPendingCalculator() throws {
        let fixture = try SoraRewardPipelineFixture()
        fixture.quotes.responses[0] = .success(SwapValues(dexId: nil, amount: "bad", rewards: []))
        fixture.assertFailure()
    }

    func testZeroQuoteIsUnavailableRatherThanAValidZeroRewardEstimate() throws {
        let fixture = try SoraRewardPipelineFixture()
        fixture.quotes.responses[0] = .success(SwapValues(dexId: nil, amount: "0", rewards: []))
        fixture.assertFailure()
    }

    func testTotalStakeFailureFinishesPendingCalculatorWithOriginalError() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.performer.failures["ErasTotalStake"] = fixture
            .failure
        fixture.assertFailure(expected: fixture.failure)
    }

    func testRewardPointsFailureFinishesPendingCalculatorWithOriginalError() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.performer.failures["ErasRewardPoints"] = fixture
            .failure
        fixture.assertFailure(expected: fixture.failure)
    }

    func testValidatorRewardFailureFinishesPendingCalculatorWithOriginalError() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.performer
            .failures["ErasValidatorReward"] = fixture.failure
        fixture.assertFailure(expected: fixture.failure)
    }

    func testUnavailableRuntimeFinishesPendingCalculator() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.registry.hasRuntime = false
        fixture.assertFailure()
    }

    func testDurationFailureFinishesPendingCalculatorWithOriginalError() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.duration.failure = fixture.failure
        fixture.assertFailure(expected: fixture.failure)
    }

    func testValidatorSnapshotFailureFinishesPendingCalculatorWithOriginalError() throws {
        let fixture = try SoraRewardPipelineFixture(); fixture.era.failure = fixture.failure
        fixture.assertFailure(expected: fixture.failure)
    }
}
