import BigInt
import XCTest
@testable import fearless

final class PortionRewardServiceTests: XCTestCase {
    func testAverageRewardFromStorageBuildsAnExecutableCalculator() throws {
        let fixture = try PortionServiceFixture(); fixture.load()
        let engine = try fixture.calculator()
        XCTAssertTrue(engine is PortionRewardCalculatorEngine)
        XCTAssertEqual(fixture.averageEarnings(engine), 36)
    }

    func testOneRewardEntryDoesNotNeedAFullHistoryWindow() throws {
        let fixture = try PortionServiceFixture(rewards: ["50"]); fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 9)
    }

    func testZeroRewardProducesFiniteZeroEarnings() throws {
        let fixture = try PortionServiceFixture(rewards: ["0"]); fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 0)
    }

    func testMissingStorageValuesDoNotDilutePresentRewards() throws {
        let fixture = try PortionServiceFixture(rewards: ["100", nil, "300"]); fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 36)
    }

    func testAllMissingStorageValuesProduceZeroEarnings() throws {
        let fixture = try PortionServiceFixture(rewards: [nil, nil]); fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 0)
    }

    func testAssetPrecisionAppliesToBothRewardAndValidatorStake() throws {
        let fixture = try PortionServiceFixture(precision: 2); fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 36)
    }

    func testStakingDurationControlsDailyEraCount() throws {
        let fixture = try PortionServiceFixture(); fixture.duration.duration = 43200; fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 72)
    }

    func testEmptyValidatorListProducesFiniteZeroEarnings() throws {
        let fixture = try PortionServiceFixture(); fixture.era.validators = []; fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 0)
    }

    func testPendingFetchCompletesWhenInitialRewardsArrive() throws {
        let fixture = try PortionServiceFixture()
        let engine = try fixture.calculator(start: { fixture.service.setup() })
        XCTAssertEqual(fixture.averageEarnings(engine), 36)
    }

    func testCachedRewardsServeSubsequentOperationsWithoutQueryingStorage() throws {
        let fixture = try PortionServiceFixture(); fixture.load()
        _ = try fixture.calculator()
        let queries = fixture.storage.requestedPaths.count
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 36)
        XCTAssertEqual(fixture.storage.requestedPaths.count, queries)
    }

    func testRepeatedSetupDoesNotStartDuplicateRewardFetches() throws {
        let fixture = try PortionServiceFixture(); fixture.load()
        let batches = fixture.manager.enqueuedBatches
        fixture.service.setup()
        let extraFetch = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.manager.enqueuedBatches > batches
        }, object: nil)
        extraFetch.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [extraFetch], timeout: 0.1), .completed)
        fixture.manager.queue.waitUntilAllOperationsAreFinished()
        XCTAssertEqual(fixture.storage.requestedPaths.count, 1)
        XCTAssertEqual(fixture.era.setups, 1)
    }

    func testThrottleThenSetupRefreshesTheRewardSnapshot() throws {
        let fixture = try PortionServiceFixture(); fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 36)
        fixture.service.throttle()
        try fixture.setRewards(["50"])
        fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 9)
    }

    func testFailedInitialStorageRequestCanRecoverOnRestart() throws {
        let fixture = try PortionServiceFixture()
        fixture.storage.failure = NSError(domain: "reward-storage", code: 1)
        fixture.load()
        fixture.service.throttle()
        fixture.storage.failure = nil
        fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 36)
    }

    func testNoConnectionCanRecoverOnRestart() throws {
        let fixture = try PortionServiceFixture(); fixture.registry.hasConnection = false; fixture.load()
        fixture.service.throttle(); fixture.registry.hasConnection = true; fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 36)
    }
}

final class EmptyPortionRewardServiceTests: XCTestCase {
    func testEmptyRewardHistoryReportsThatEarningsAreUnavailable() throws {
        let fixture = try PortionServiceFixture(rewards: [])
        fixture.load()
        XCTAssertThrowsError(try fixture.calculator()) { error in
            guard case RewardCalculatorEngineError.missingRewardHistory = error else {
                return XCTFail("Unexpected reward error: \(error)")
            }
        }
    }
}
