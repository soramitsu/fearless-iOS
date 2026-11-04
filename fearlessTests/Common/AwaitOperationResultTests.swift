import Foundation
import XCTest
@testable import fearless

final class AwaitOperationResultTests: XCTestCase {
    func testQueuedSuccessPublishesExactValueAndCompletesOnce() throws {
        let fixture = AwaitOperationFixture()
        defer { fixture.stop() }
        fixture.start()
        XCTAssertTrue(fixture.operation.isAsynchronous)
        XCTAssertTrue(fixture.operation.isExecuting)
        XCTAssertFalse(fixture.operation.isFinished)
        fixture.finishAction(.success(734))
        fixture.waitForCompletion()
        XCTAssertEqual(try fixture.operation.result?.get(), 734)
        XCTAssertFalse(fixture.operation.isExecuting)
        XCTAssertTrue(fixture.operation.isFinished)
        XCTAssertEqual(fixture.completions.value, 1)
    }

    func testQueuedFailurePreservesOriginalError() {
        let fixture = AwaitOperationFixture()
        defer { fixture.stop() }
        fixture.start()
        fixture.finishAction(.failure(AwaitOperationProbeError.unavailable))
        fixture.waitForCompletion()
        XCTAssertThrowsError(try fixture.operation.result?.get()) { error in
            XCTAssertEqual(error as? AwaitOperationProbeError, .unavailable)
        }
        XCTAssertEqual(fixture.completions.value, 1)
    }

    func testConfiguredResultSkipsAsyncClosureAndClearsConfiguration() throws {
        let calls = AwaitOperationCount()
        let configurations = AwaitOperationCount()
        let operation = AwaitOperation<Int> { calls.increment(); return 99 }
        operation.configurationBlock = { [weak operation] in
            configurations.increment()
            operation?.result = .success(41)
        }
        operation.start()
        XCTAssertTrue(operation.isFinished)
        XCTAssertEqual(try operation.result?.get(), 41)
        XCTAssertEqual(configurations.value, 1)
        XCTAssertEqual(calls.value, 0)
        XCTAssertNil(operation.configurationBlock)
    }

    func testDuplicateStartAndMainCannotExecuteClosureAgain() throws {
        let fixture = AwaitOperationFixture()
        defer { fixture.stop() }
        fixture.start()
        fixture.operation.start()
        fixture.operation.main()
        fixture.finishAction(.success(29))
        fixture.waitForCompletion()
        fixture.operation.start()
        fixture.operation.main()
        fixture.operation.finish()
        XCTAssertEqual(fixture.gate.calls, 1)
        XCTAssertEqual(try fixture.operation.result?.get(), 29)
        XCTAssertEqual(fixture.completions.value, 1)
    }

    func testDirectMainRetainsSupportedExecutionPath() throws {
        let fixture = AwaitOperationFixture()
        defer { fixture.stop() }
        let finished = expectation(description: "Direct main finished")
        let observation = fixture.operation.observe(\.isFinished, options: [.new]) { _, change in
            if change.newValue == true {
                finished.fulfill()
            }
        }
        defer { observation.invalidate() }
        fixture.operation.main()
        XCTAssertEqual(XCTWaiter.wait(for: [fixture.gate.entered], timeout: 2), .completed)
        fixture.finishAction(.success(58))
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(try fixture.operation.result?.get(), 58)
    }

    func testCancellationAfterSuccessRetainsCompletedResult() throws {
        let fixture = AwaitOperationFixture()
        defer { fixture.stop() }
        fixture.start()
        fixture.finishAction(.success(63))
        fixture.waitForCompletion()
        fixture.operation.cancel()
        XCTAssertEqual(try fixture.operation.result?.get(), 63)
        XCTAssertTrue(fixture.operation.isFinished)
        XCTAssertEqual(fixture.completions.value, 1)
    }

    func testImmediateSuccessGraphsReleaseSynchronousSerialWaiters() {
        assertImmediateGraphs(failure: false, width: 1)
    }

    func testImmediateFailureGraphsReleaseSynchronousSerialWaiters() {
        assertImmediateGraphs(failure: true, width: 1)
    }

    func testImmediateSuccessGraphsReleaseSynchronousConcurrentWaiters() {
        assertImmediateGraphs(failure: false, width: 4)
    }

    func testImmediateFailureGraphsReleaseSynchronousConcurrentWaiters() {
        assertImmediateGraphs(failure: true, width: 4)
    }

    private func assertImmediateGraphs(failure: Bool, width: Int, file: StaticString = #filePath, line: UInt = #line) {
        let completed = expectation(description: "Dependent async graph releases Foundation synchronous waiter")
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = width
        // A bounded XCTest wait keeps a state-notification deadlock observable as a failure.
        // Waiting synchronously on the worker is the supported Foundation API that regressed.
        DispatchQueue.global().async {
            for iteration in 0 ..< 300 {
                do {
                    try autoreleasepool {
                        let first = AwaitOperation<Int> {
                            if failure {
                                throw AwaitOperationProbeError.unavailable
                            }
                            return iteration
                        }
                        let last = AwaitOperation<Int> { try XCTUnwrap(first.result).get() + 1 }
                        last.addDependency(first)
                        queue.addOperations([first, last], waitUntilFinished: true)
                        XCTAssertTrue(first.isFinished, file: file, line: line)
                        XCTAssertTrue(last.isFinished, file: file, line: line)
                        if failure {
                            XCTAssertThrowsError(try XCTUnwrap(last.result).get(), file: file, line: line) {
                                XCTAssertEqual($0 as? AwaitOperationProbeError, .unavailable, file: file, line: line)
                            }
                        } else {
                            XCTAssertEqual(try? last.result?.get(), iteration + 1, file: file, line: line)
                        }
                    }
                } catch {
                    XCTFail("Unexpected graph verification error: \(error)", file: file, line: line)
                }
            }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 10)
    }
}
