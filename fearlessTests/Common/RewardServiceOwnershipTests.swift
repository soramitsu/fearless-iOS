import RobinHood
import XCTest
@testable import fearless

final class RewardServiceOwnershipTests: XCTestCase {
    func testOldRewardResponseCannotReplaceRestartedSnapshot() throws {
        let old = ControlledPortionStorage.Request(["1000"], held: true)
        let current = ControlledPortionStorage.Request(["50"])
        let fixture = try PortionServiceFixture(storageFactory: ControlledPortionStorage([old, current]))
        fixture.service.setup()
        XCTAssertEqual(XCTWaiter.wait(for: [old.started], timeout: 2), .completed)
        old.observeCompletion()
        fixture.service.throttle(); fixture.service.setup()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 9)
        old.release()
        XCTAssertEqual(XCTWaiter.wait(for: [old.completed], timeout: 2), .completed)
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 9)
    }

    func testOldStorageFailureCannotInvalidateRestartedSnapshot() throws {
        let old = ControlledPortionStorage.Request(
            [],
            held: true,
            failure: NSError(domain: "old storage", code: 1)
        )
        let current = ControlledPortionStorage.Request(["50"])
        let fixture = try PortionServiceFixture(storageFactory: ControlledPortionStorage([old, current]))
        fixture.service.setup()
        XCTAssertEqual(XCTWaiter.wait(for: [old.started], timeout: 2), .completed)
        old.observeCompletion()
        fixture.service.throttle(); fixture.service.setup()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 9)
        old.release()
        XCTAssertEqual(XCTWaiter.wait(for: [old.completed], timeout: 2), .completed)
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 9)
    }

    func testCurrentHeldResponseFulfillsPendingCalculator() throws {
        let request = ControlledPortionStorage.Request(["100", "300"], held: true)
        let fixture = try PortionServiceFixture(storageFactory: ControlledPortionStorage([request]))
        fixture.service.setup()
        XCTAssertEqual(XCTWaiter.wait(for: [request.started], timeout: 2), .completed)
        let operation = fixture.service.fetchCalculatorOperation()
        let completed = expectation(description: "pending calculator")
        operation.completionBlock = { completed.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        request.release()
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
        let engine = try XCTUnwrap(operation.result).get()
        XCTAssertEqual(fixture.averageEarnings(engine), 36)
    }

    func testThrottleCompletesPendingCalculatorAndIgnoresLateInitialResponse() throws {
        let request = ControlledPortionStorage.Request(["1000"], held: true)
        let current = ControlledPortionStorage.Request(["50"])
        let fixture = try PortionServiceFixture(storageFactory: ControlledPortionStorage([request, current]))
        fixture.service.setup()
        XCTAssertEqual(XCTWaiter.wait(for: [request.started], timeout: 2), .completed)
        request.observeCompletion()
        let operation = fixture.service.fetchCalculatorOperation()
        let completed = expectation(description: "throttled pending calculator finishes")
        let premature = expectation(description: "calculator waits for the held initial reward")
        premature.isInverted = true
        operation.completionBlock = { completed.fulfill(); premature.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        XCTAssertEqual(XCTWaiter.wait(for: [premature], timeout: 0.1), .completed)
        fixture.service.throttle(); fixture.service.throttle()
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed)
        if status == .completed {
            XCTAssertThrowsError(try XCTUnwrap(operation.result).get()) {
                XCTAssertEqual($0 as NSError, BaseOperationError.parentOperationCancelled as NSError)
            }
        }
        request.release()
        XCTAssertEqual(XCTWaiter.wait(for: [request.completed], timeout: 2), .completed)
        fixture.service.setup()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 9)
    }

    func testThrottlePreservesAnAlreadyCompletedCachedSnapshot() throws {
        let fixture = try PortionServiceFixture(); fixture.load()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 36)
        fixture.service.throttle()
        XCTAssertEqual(fixture.averageEarnings(try fixture.calculator()), 36)
        XCTAssertEqual(fixture.storage.requestedPaths.count, 1)
    }

    func testRepeatedInflationSetupInitializesValidatorDependencyOnlyOnce() throws {
        let fixture = try InflationStorageFixture()
        try fixture.storeIssuance("1000")
        fixture.service.setup(); fixture.service.setup()
        _ = try fixture.calculator()
        XCTAssertEqual(fixture.era.setups, 1)
    }
}

final class ConcurrentPortionRewardServiceTests: XCTestCase {
    func testConcurrentPendingRequestsEachReceiveOneCurrentCalculator() throws {
        for _ in 0 ..< 16 {
            let request = ControlledPortionStorage.Request(["100", "300"], held: true)
            let fixture = try PortionServiceFixture(storageFactory: ControlledPortionStorage([request]))
            fixture.manager.queue.maxConcurrentOperationCount = 64
            fixture.service.setup()
            XCTAssertEqual(XCTWaiter.wait(for: [request.started], timeout: 2), .completed)
            let started = expectation(description: "all calculator operations started")
            let completed = expectation(description: "all pending calculators complete")
            started.expectedFulfillmentCount = 32
            completed.expectedFulfillmentCount = 32
            let operations = (0 ..< 32).map { _ in fixture.service.fetchCalculatorOperation() }
            let observations = operations.map { operation in
                operation.observe(\.isExecuting, options: [.new]) { _, change in
                    if change.newValue == true { started.fulfill() }
                }
            }
            operations.forEach { $0.completionBlock = { completed.fulfill() } }
            fixture.manager.enqueue(operations: operations, in: .transient)
            XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 2), .completed)
            request.release()
            XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
            for operation in operations {
                XCTAssertEqual(fixture.averageEarnings(try XCTUnwrap(operation.result).get()), 36)
            }
            withExtendedLifetime(observations) {}
        }
    }
}
