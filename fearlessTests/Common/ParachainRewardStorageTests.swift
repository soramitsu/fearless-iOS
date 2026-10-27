import XCTest
@testable import fearless

final class ParachainRewardStorageTests: XCTestCase {
    func testRealScaleIssuanceAndStakedStorageBuildExecutableCalculator() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.storeIssuance("1000")
        fixture.service.setup(); let engine = try fixture.calculator()
        XCTAssertTrue(engine is ParachainRewardCalculatorEngine)
        RewardEngineFixture.assertRate(fixture.earnings(engine), 0.05)
        XCTAssertEqual(fixture.provider.storageKeys, [fixture.key])
    }

    func testZeroIssuanceProducesExpectedFiniteRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.set(.staked, value: "500")
        try fixture.storeIssuance("0"); fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0)
    }

    func testZeroStakeProducesExpectedFiniteRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.set(.staked, value: "0")
        try fixture.storeIssuance("1000"); fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0)
    }

    func testHigherIssuanceProducesExpectedFiniteRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.set(.staked, value: "500")
        try fixture.storeIssuance("2000"); fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0.1)
    }

    func testLargerStakedAmountProducesExpectedFiniteRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.set(.staked, value: "1000")
        try fixture.storeIssuance("1000"); fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0.025)
    }

    func testLargeUnsignedAmountsProducesExpectedFiniteRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture
            .set(.staked, value: "500000000000000000000000000000")
        try fixture.storeIssuance("1000000000000000000000000000000"); fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0.05)
    }

    func testMissingStakedValueProducesUnavailableZeroRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.set(.staked, value: nil)
        try fixture.storeIssuance("1000"); fixture.service.setup()
        XCTAssertEqual(fixture.earnings(try fixture.calculator()), 0)
    }

    func testMalformedStakedValueProducesUnavailableZeroRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.set(.staked, value: "not an amount")
        try fixture.storeIssuance("1000"); fixture.service.setup()
        XCTAssertEqual(fixture.earnings(try fixture.calculator()), 0)
    }

    func testNegativeStakedValueProducesUnavailableZeroRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.set(.staked, value: "-1")
        try fixture.storeIssuance("1000"); fixture.service.setup()
        XCTAssertEqual(fixture.earnings(try fixture.calculator()), 0)
    }

    func testPrecisionAppliesToBothIssuanceAndStakedAmount() throws {
        let fixture = try ParachainRewardStorageFixture(precision: 18)
        try fixture.storeIssuance("1000"); fixture.service.setup()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0.05)
    }

    func testPendingCalculatorCompletesWhenSubscriptionStarts() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.storeIssuance("1000")
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        RewardEngineFixture.assertRate(fixture.earnings(engine), 0.05)
    }

    func testCachedIssuanceDoesNotCreateExtraSubscription() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.load()
        RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0.05)
        XCTAssertEqual(fixture.provider.storageKeys.count, 1)
    }

    func testAbsentCandidatesProduceZeroMaximumAndRetainNetworkAverage() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.load()
        let engine = try fixture.calculator()
        XCTAssertEqual(engine.calculateMaxEarnings(amount: 100, isCompound: false, period: .year), 0)
        RewardEngineFixture.assertRate(fixture.earnings(engine), 0.05)
    }

    func testMaximumUsesElectedCollatorAprFromOperationPipeline() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.electCandidates(); try fixture.load()
        let engine = try fixture.calculator()
        RewardEngineFixture.assertRate(
            engine.calculateMaxEarnings(amount: 100, isCompound: false, period: .year),
            0.12
        )
        XCTAssertEqual(
            fixture.operations.rewards.requested,
            [fixture.operations.first, fixture.operations.second]
        )
    }

    func testSelectedCollatorUsesItsOwnApr() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.electCandidates(); try fixture.load()
        let engine = try fixture.calculator()
        RewardEngineFixture.assertRate(
            engine
                .calculatorReturn(
                    isCompound: false,
                    period: .year,
                    type: .max(fixture.operations.first)
                ),
            0.08
        )
    }

    func testUnknownSelectedCollatorProducesZero() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.electCandidates(); try fixture.load()
        XCTAssertEqual(
            try fixture.calculator()
                .calculatorReturn(
                    isCompound: false,
                    period: .year,
                    type: .max(Data(repeating: 9, count: 32))
                ),
            0
        )
    }

    func testEmptySelectedListDoesNotUseUnelectedHighApr() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.electCandidates()
        try fixture.set(.selectedCandidates, value: [String]()); try fixture.load()
        XCTAssertEqual(
            try fixture.calculator().calculateMaxEarnings(amount: 100, isCompound: false, period: .year),
            0
        )
    }

    func testIndexerFailureKeepsNetworkAverageWithoutFabricatedMaximum() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.electCandidates()
        fixture.operations.rewards.failure = fixture.failure; try fixture.load()
        let engine = try fixture.calculator()
        RewardEngineFixture.assertRate(fixture.earnings(engine), 0.05)
        XCTAssertEqual(engine.calculateMaxEarnings(amount: 100, isCompound: false, period: .year), 0)
    }

    func testMissingCommissionDoesNotBlockNetworkRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture.set(.collatorCommission, value: nil)
        try fixture.load(); RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0.05)
    }

    func testMalformedCommissionDoesNotBlockNetworkRate() throws {
        let fixture = try ParachainRewardStorageFixture(); try fixture
            .set(.collatorCommission, value: "unknown")
        try fixture.load(); RewardEngineFixture.assertRate(fixture.earnings(try fixture.calculator()), 0.05)
    }
}
