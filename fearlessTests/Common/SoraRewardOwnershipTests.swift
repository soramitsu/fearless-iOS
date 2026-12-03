import RobinHood
import XCTest
@testable import fearless

final class SoraRewardOwnershipTests: XCTestCase {
    private func waitForRequests(_ fixture: SoraRewardPipelineFixture, count: Int) {
        let completed = expectation(description: "SORA prefix requests captured their inputs")
        fixture.performer.whenCallsReach(count) { completed.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
    }

    func testThrottleFinishesPendingCalculatorWithoutWaitingForRemoteResponse() throws {
        let fixture = try SoraRewardPipelineFixture(); let gate = RewardPrefixGate()
        defer { gate.release() }
        fixture.performer.gate = gate
        fixture.service.setup(); waitForRequests(fixture, count: 3)
        let operation = fixture.service.fetchCalculatorOperation()
        let completed = expectation(description: "throttle settles the pending calculator")
        let pending = expectation(description: "held remote cannot finish yet"); pending.isInverted = true
        operation.completionBlock = { completed.fulfill(); pending.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        XCTAssertEqual(XCTWaiter.wait(for: [pending], timeout: 0.1), .completed)
        fixture.service.throttle(); fixture.service.throttle()
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed)
        guard status == .completed else { return }
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get()) {
            XCTAssertEqual($0 as NSError, BaseOperationError.parentOperationCancelled as NSError)
        }
    }

    func testRestartStartsAnotherReadOnlyFetch() throws {
        let fixture = try SoraRewardPipelineFixture()
        _ = try fixture.calculator(start: { fixture.service.setup() })
        fixture.service.throttle()
        try fixture.performer.set(
            "ErasValidatorReward",
            value: ["1": "20000000000000000000", "2": "20000000000000000000"]
        )
        fixture.service.setup(); waitForRequests(fixture, count: 6)
        XCTAssertEqual(fixture.quotes.received.count, 2)
        XCTAssertEqual(fixture.era.setups, 2)
    }

    private func checkEarlierResponse(failed: Bool) throws {
        let fixture = try SoraRewardPipelineFixture(); let old = RewardPrefixGate(); let current =
            RewardPrefixGate()
        defer { old.release(); current.release() }
        fixture.performer.gate = old
        if failed { fixture.performer.failures["ErasRewardPoints"] = fixture.failure }
        fixture.service.setup(); waitForRequests(fixture, count: 3)
        fixture.service.throttle()
        fixture.performer.gate = current; fixture.performer.failures = [:]
        try fixture.performer.set(
            "ErasValidatorReward",
            value: ["1": "20000000000000000000", "2": "20000000000000000000"]
        )
        fixture.service.setup(); waitForRequests(fixture, count: 6)
        let operation = fixture.service.fetchCalculatorOperation()
        let completed = expectation(description: "new reward generation finishes calculator")
        let unchanged = expectation(description: "old generation must not finish new calculator"); unchanged
            .isInverted = true
        operation.completionBlock = { completed.fulfill(); unchanged.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        old.release()
        XCTAssertEqual(XCTWaiter.wait(for: [unchanged], timeout: 0.1), .completed)
        current.release()
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
        fixture.assertAverage(try XCTUnwrap(operation.result).get(), 0.019)
        fixture.assertAverage(try fixture.calculator(), 0.019)
    }

    func testEarlierSuccessCannotFinishRestartedPendingCalculator() throws {
        try checkEarlierResponse(failed: false)
    }

    func testEarlierFailureCannotFinishRestartedPendingCalculator() throws {
        try checkEarlierResponse(failed: true)
    }

    func testConcurrentPendingCalculatorsAllCompleteFromOneFetch() throws {
        let fixture = try SoraRewardPipelineFixture(); let gate = RewardPrefixGate()
        defer { gate.release() }
        fixture.performer.gate = gate
        fixture.service.setup(); waitForRequests(fixture, count: 3)
        let operations = (0 ..< 12).map { _ in fixture.service.fetchCalculatorOperation() }
        let done = operations.map { operation -> XCTestExpectation in
            let completed = expectation(description: "each concurrent calculator completes once")
            operation.completionBlock = { completed.fulfill() }; return completed
        }
        fixture.manager.enqueue(operations: operations, in: .transient)
        gate.release()
        XCTAssertEqual(XCTWaiter.wait(for: done, timeout: 2), .completed)
        for operation in operations { fixture.assertAverage(try XCTUnwrap(operation.result).get()) }
        XCTAssertEqual(fixture.quotes.received.count, 1)
    }

    func testCachedSnapshotStillServesAfterThrottle() throws {
        let fixture = try SoraRewardPipelineFixture()
        _ = try fixture.calculator(start: { fixture.service.setup() })
        fixture.service.throttle()
        fixture.assertAverage(try fixture.calculator())
        XCTAssertEqual(fixture.quotes.received.count, 1)
    }
}
