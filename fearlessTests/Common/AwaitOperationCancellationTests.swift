import Foundation
import XCTest
@testable import fearless

final class AwaitOperationCancellationTests: XCTestCase {
    func testCancellationBeforeStartSkipsConfigurationAndClosure() {
        let calls = AwaitOperationCount()
        let operation = AwaitOperation<Int> { calls.increment(); return 99 }
        operation.configurationBlock = { calls.increment() }
        operation.cancel()
        operation.start()
        XCTAssertTrue(operation.isFinished)
        XCTAssertFalse(operation.isExecuting)
        XCTAssertNil(operation.result)
        XCTAssertEqual(calls.value, 0)
    }

    func testCancellationReachesCooperativeTaskAndCompletesOnce() {
        let fixture = AwaitOperationFixture(cooperative: true)
        defer { fixture.stop() }
        fixture.start()
        fixture.operation.cancel()
        fixture.operation.cancel()
        wait(for: [fixture.gate.cancelled], timeout: 2)
        fixture.waitForCompletion()
        XCTAssertNil(fixture.operation.result)
        XCTAssertTrue(fixture.operation.isFinished)
        XCTAssertEqual(fixture.gate.cancellations, 1)
        XCTAssertEqual(fixture.completions.value, 1)
    }

    func testLateSuccessCannotPublishAfterCancellationOrBlockDependency() {
        let fixture = AwaitOperationFixture()
        defer { fixture.stop() }
        let dependentFinished = expectation(description: "Cancelled dependency releases downstream operation")
        let observedResult = AwaitOperationCount()
        let dependent = BlockOperation {
            if fixture.operation.result != nil {
                observedResult.increment()
            }
            dependentFinished.fulfill()
        }
        dependent.addDependency(fixture.operation)
        fixture.start()
        fixture.queue.addOperation(dependent)
        fixture.operation.cancel()
        wait(for: [dependentFinished], timeout: 2)
        fixture.waitForCompletion()
        // The action is deliberately noncooperative and has not returned yet.
        XCTAssertNil(fixture.operation.result)
        XCTAssertEqual(observedResult.value, 0)
        fixture.finishAction(.success(999))
        XCTAssertNil(fixture.operation.result)
        XCTAssertEqual(fixture.completions.value, 1)
    }

    func testLateErrorCannotReplaceCancelledResult() {
        let fixture = AwaitOperationFixture()
        defer { fixture.stop() }
        fixture.start()
        fixture.operation.cancel()
        fixture.waitForCompletion()
        fixture.finishAction(.failure(AwaitOperationProbeError.unavailable))
        XCTAssertNil(fixture.operation.result)
        XCTAssertEqual(fixture.completions.value, 1)
    }

    func testCancelledOperationCanDeallocateWhileActionIsStillSuspended() {
        let gate = AwaitOperationGate()
        var operation: AwaitOperation<Int>? = AwaitOperation { try await gate.run() }
        weak var weakOperation = operation
        operation?.start()
        XCTAssertEqual(XCTWaiter.wait(for: [gate.entered], timeout: 2), .completed)
        operation?.cancel()
        operation = nil
        XCTAssertNil(weakOperation)
        gate.resolve(.success(7))
        wait(for: [gate.returned], timeout: 2)
    }

    func testSynchronousObserverCanReadStateAndCancelWhenExecutionBegins() {
        let calls = AwaitOperationCount()
        let operation = AwaitOperation<Int> { calls.increment(); return 44 }
        let notifications = AwaitOperationCount()
        let observation = operation.observe(\.isExecuting, options: [.new]) { observed, change in
            if change.newValue == true {
                XCTAssertFalse(observed.isFinished)
                notifications.increment()
                observed.cancel()
            }
        }
        defer { observation.invalidate() }
        operation.start()
        XCTAssertTrue(operation.isFinished)
        XCTAssertFalse(operation.isExecuting)
        XCTAssertNil(operation.result)
        XCTAssertEqual(calls.value, 0)
        XCTAssertEqual(notifications.value, 1)
    }

    func testPriorObserverFinishingOperationCannotReviveItsExecution() {
        let calls = AwaitOperationCount()
        let operation = AwaitOperation<Int> { calls.increment(); return 54 }
        let observation = operation.observe(\.isExecuting, options: [.prior]) { observed, change in
            if change.isPrior {
                observed.finish()
            }
        }
        defer { observation.invalidate() }
        operation.start()
        XCTAssertTrue(operation.isFinished)
        XCTAssertFalse(operation.isExecuting)
        XCTAssertNil(operation.result)
        XCTAssertEqual(calls.value, 0)
    }

    func testExplicitFinishCancelsTaskAndCannotPublishLateValue() {
        let fixture = AwaitOperationFixture()
        defer { fixture.stop() }
        fixture.start()
        fixture.operation.finish()
        wait(for: [fixture.gate.cancelled], timeout: 2)
        fixture.waitForCompletion()
        fixture.finishAction(.success(22))
        XCTAssertNil(fixture.operation.result)
        XCTAssertTrue(fixture.operation.isFinished)
        XCTAssertEqual(fixture.completions.value, 1)
    }

    func testPriorObserverRestartCannotDuplicateExecutionTransition() {
        assertPriorReentry { $0.start() }
    }

    func testPriorObserverMainCannotDuplicateExecutionTransition() {
        assertPriorReentry { $0.main() }
    }

    private func assertPriorReentry(_ invoke: @escaping (AwaitOperation<Int>) -> Void, file: StaticString = #filePath, line: UInt = #line) {
        let fixture = AwaitOperationFixture()
        defer { fixture.stop() }
        let notifications = AwaitOperationCount()
        let observation = fixture.operation.observe(\.isExecuting, options: [.prior]) { observed, change in
            if change.isPrior, !observed.isExecuting, !observed.isFinished {
                notifications.increment()
                if notifications.value == 1 {
                    invoke(observed)
                }
            }
        }
        defer { observation.invalidate() }
        fixture.start(file: file, line: line)
        XCTAssertEqual(notifications.value, 1, file: file, line: line)
        fixture.finishAction(.success(44), file: file, line: line)
        fixture.waitForCompletion(file: file, line: line)
        XCTAssertEqual(fixture.gate.calls, 1, file: file, line: line)
        XCTAssertEqual(fixture.completions.value, 1, file: file, line: line)
        XCTAssertEqual(try? fixture.operation.result?.get(), 44, file: file, line: line)
    }
}
