@testable import fearless
import RobinHood
import SSFRuntimeCodingService
import SSFUtils
import XCTest

final class RuntimeProviderWaiterContractTests: XCTestCase {
    func testQueuedCoderRequestReceivesCurrentSnapshotVersions() throws {
        let fixture = RuntimeProviderLifecycleFixture()
        let operation = try enqueueWaiter(fixture)
        let finished = expectation(description: "Coder returned")
        operation.completionBlock = { finished.fulfill() }
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 7, txVersion: 9))
        fixture.provider.setup(); fixture.queue.complete(at: 0)
        wait(for: [finished], timeout: 2)
        let coder = try XCTUnwrap(operation.result).get()
        XCTAssertEqual(coder.specVersion, 7); XCTAssertEqual(coder.txVersion, 9)
        let encoder = coder.createEncoder()
        try encoder.appendU32(json: .stringValue("16909060"))
        let bytes = try encoder.encode()
        XCTAssertEqual(bytes, Data([4, 3, 2, 1]))
        let decoder = try coder.createDecoder(from: bytes)
        XCTAssertEqual(try decoder.readU32(), .stringValue("16909060"))
        XCTAssertEqual(decoder.remained, 0)
        XCTAssertTrue(fixture.provider.pendingRequests.isEmpty)
    }

    func testCleanupResolvesPendingCoderWithUnavailableError() throws {
        let fixture = RuntimeProviderLifecycleFixture(); let operation = try enqueueWaiter(fixture)
        let finished = expectation(description: "Pending coder released")
        operation.completionBlock = { finished.fulfill() }
        fixture.provider.cleanup(); wait(for: [finished], timeout: 2)
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get()) {
            XCTAssertTrue($0 is fearless.RuntimeProviderError)
        }
        XCTAssertTrue(fixture.provider.pendingRequests.isEmpty)
    }

    func testFailedBuildResolvesPendingCoderWithoutWaitingForCleanup() throws {
        let fixture = RuntimeProviderLifecycleFixture(); let operation = try enqueueWaiter(fixture)
        let finished = expectation(description: "Failed build releases waiter")
        operation.completionBlock = { finished.fulfill() }
        fixture.cold.nextResult = .failure(NSError(domain: "RuntimeSnapshot", code: 9))
        fixture.provider.setup(); fixture.queue.complete(at: 0)
        let completed = XCTWaiter.wait(for: [finished], timeout: 2)
        XCTAssertEqual(completed, .completed)
        fixture.provider.cleanup()
        if completed != .completed {
            let drained = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in operation.isFinished }, object: nil
            )
            wait(for: [drained], timeout: 2)
        }
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get())
    }

    func testUnavailableBuildResolvesPendingCoderWithoutWaitingForCleanup() throws {
        let fixture = RuntimeProviderLifecycleFixture(); let operation = try enqueueWaiter(fixture)
        let finished = expectation(description: "Nil snapshot releases waiter")
        operation.completionBlock = { finished.fulfill() }
        fixture.provider.setup(); fixture.queue.complete(at: 0)
        let completed = XCTWaiter.wait(for: [finished], timeout: 2)
        XCTAssertEqual(completed, .completed)
        fixture.provider.cleanup()
        if completed != .completed {
            let drained = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in operation.isFinished }, object: nil
            )
            wait(for: [drained], timeout: 2)
        }
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get())
    }

    func testReadySnapshotWithoutMetadataThrowsUnavailable() async {
        let fixture = RuntimeProviderLifecycleFixture(hasMetadata: false)
        do {
            _ = try await fixture.provider.readySnapshot(); XCTFail("Missing metadata must reject")
        } catch { XCTAssertTrue(error is fearless.RuntimeProviderError) }
        XCTAssertTrue(fixture.queue.submitted.isEmpty)
    }

    func testReadySnapshotWithoutTypesThrowsUnavailable() async {
        let fixture = RuntimeProviderLifecycleFixture(hasTypes: false)
        do {
            _ = try await fixture.provider.readySnapshot(); XCTFail("Missing types must reject")
        } catch { XCTAssertTrue(error is fearless.RuntimeProviderError) }
        XCTAssertTrue(fixture.queue.submitted.isEmpty)
    }

    func testReadySnapshotRegistersCompletionBeforeQueueMayFinish() async throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 7, txVersion: 9))
        let request = Task { try await fixture.provider.readySnapshot() }
        let installed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                fixture.queue.submitted.first?.completionBlock != nil
            }, object: nil
        )
        await fulfillment(of: [installed], timeout: 2)
        let completionWasReady = fixture.queue.hadCompletionWhenEnqueued
        // Deliver only after the continuation is installed, so the red baseline returns safely.
        let operation = try XCTUnwrap(fixture.queue.submitted.first)
        let completion = try XCTUnwrap(operation.completionBlock)
        operation.main()
        completion()
        let snapshot = try await request.value
        XCTAssertEqual(snapshot.specVersion, 7)
        XCTAssertEqual(snapshot.txVersion, 9)
        XCTAssertEqual(fixture.provider.runtimeSnapshot?.specVersion, 7)
        XCTAssertEqual(fixture.events.events.count, 1)
        XCTAssertEqual(completionWasReady, [true])
    }

    func testReadySnapshotCanFinishSynchronouslyDuringEnqueue() async throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.queue.completesSynchronously = true
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 8))
        let snapshot = try await fixture.provider.readySnapshot()
        XCTAssertEqual(snapshot.specVersion, 8)
        XCTAssertEqual(fixture.queue.hadCompletionWhenEnqueued, [true])
        XCTAssertEqual(fixture.events.events.count, 1)
    }

    func testReadySnapshotCompletedAfterCleanupCannotReturnStaleRuntime() async throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 8))
        let task = Task { try await fixture.provider.readySnapshot() }
        let installed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in !fixture.queue.submitted.isEmpty }, object: nil
        )
        await fulfillment(of: [installed], timeout: 2)
        let delayed = try XCTUnwrap(fixture.queue.finishWork(at: 0))
        fixture.provider.cleanup()
        delayed()
        do {
            _ = try await task.value
            XCTFail("A cleaned-up runtime request must reject its stale result")
        } catch { XCTAssertTrue(error is fearless.RuntimeProviderError) }
        XCTAssertNil(fixture.provider.runtimeSnapshot)
        XCTAssertTrue(fixture.events.events.isEmpty)
    }

    private func enqueueWaiter(
        _ fixture: RuntimeProviderLifecycleFixture
    ) throws -> BaseOperation<RuntimeCoderFactoryProtocol> {
        let operation = fixture.provider.fetchCoderFactoryOperation()
        operation.start()
        let registered = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in fixture.provider.pendingRequests.count == 1 }, object: nil
        )
        wait(for: [registered], timeout: 2)
        return operation
    }
}
