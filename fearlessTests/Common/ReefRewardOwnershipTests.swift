import RobinHood
import XCTest
@testable import fearless

final class ReefRewardOwnershipTests: XCTestCase {
    private func waitForRequests(_ fixture: ReefRewardServiceFixture, count: Int) {
        let completed = expectation(description: "all three prefix reads captured their request data")
        fixture.performer.whenCallsReach(count) { completed.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
    }

    func testEarlierFetchCannotReplaceRestartedSnapshot() throws {
        let fixture = try ReefRewardServiceFixture(); let old = RewardPrefixGate()
        fixture.performer.gate = old
        fixture.service.setup(); waitForRequests(fixture, count: 3)
        fixture.service.throttle()
        fixture.performer.gate = nil
        try fixture.performer.set("ErasValidatorReward", value: ["1": "20", "2": "20"])
        let current = try fixture.calculator(start: { fixture.service.setup() })
        RewardEngineFixture.assertRate(current.calculateAvgEarnings(
            amount: 100, isCompound: false, period: .day
        ), 0.038)
        old.release()
        let again = try fixture.calculator()
        RewardEngineFixture.assertRate(again.calculateAvgEarnings(
            amount: 100, isCompound: false, period: .day
        ), 0.038)
    }

    func testEarlierFailedFetchCannotInvalidateRestartedSnapshot() throws {
        let fixture = try ReefRewardServiceFixture(); let old = RewardPrefixGate()
        fixture.performer.gate = old
        fixture.performer.failures["ErasRewardPoints"] = fixture.failure
        fixture.service.setup(); waitForRequests(fixture, count: 3)
        fixture.service.throttle()
        fixture.performer.gate = nil; fixture.performer.failures = [:]
        let current = try fixture.calculator(start: { fixture.service.setup() })
        RewardEngineFixture.assertRate(current.calculateAvgEarnings(
            amount: 100, isCompound: false, period: .day
        ), 0.019)
        old.release()
        let again = try fixture.calculator()
        RewardEngineFixture.assertRate(again.calculateAvgEarnings(
            amount: 100, isCompound: false, period: .day
        ), 0.019)
    }

    func testThrottleFinishesPendingCalculatorWithoutWaitingForOldFetch() throws {
        let fixture = try ReefRewardServiceFixture(); let gate = RewardPrefixGate()
        defer { gate.release() }
        fixture.performer.gate = gate
        fixture.service.setup(); waitForRequests(fixture, count: 3)
        let operation = fixture.service.fetchCalculatorOperation()
        let completed = expectation(description: "throttle cancels pending request")
        let pending = expectation(description: "held remote request cannot complete calculator")
        pending.isInverted = true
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

    private func checkOldFetchWhileCurrentIsPending(failed: Bool) throws {
        let fixture = try ReefRewardServiceFixture()
        let old = RewardPrefixGate(); let current = RewardPrefixGate()
        defer { old.release(); current.release() }
        fixture.performer.gate = old
        if failed { fixture.performer.failures["ErasRewardPoints"] = fixture.failure }
        fixture.service.setup(); waitForRequests(fixture, count: 3)
        fixture.service.throttle()
        fixture.performer.gate = current; fixture.performer.failures = [:]
        try fixture.performer.set("ErasValidatorReward", value: ["1": "20", "2": "20"])
        fixture.service.setup(); waitForRequests(fixture, count: 6)

        let operation = fixture.service.fetchCalculatorOperation()
        let completed = expectation(description: "current snapshot completes pending calculator")
        let unchanged = expectation(description: "earlier response must not complete current request")
        unchanged.isInverted = true
        operation.completionBlock = { completed.fulfill(); unchanged.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        old.release()
        XCTAssertEqual(XCTWaiter.wait(for: [unchanged], timeout: 0.1), .completed)
        current.release()
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
        let calculator = try XCTUnwrap(operation.result).get()
        RewardEngineFixture.assertRate(calculator.calculateAvgEarnings(
            amount: 100, isCompound: false, period: .day
        ), 0.038)
    }

    func testEarlierSuccessCannotCompleteRestartedPendingCalculator() throws {
        try checkOldFetchWhileCurrentIsPending(failed: false)
    }

    func testEarlierFailureCannotCompleteRestartedPendingCalculator() throws {
        try checkOldFetchWhileCurrentIsPending(failed: true)
    }
}
