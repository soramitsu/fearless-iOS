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
}
