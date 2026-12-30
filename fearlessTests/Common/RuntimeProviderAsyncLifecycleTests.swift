import Foundation
import RobinHood
import SSFRuntimeCodingService
import XCTest
@testable import fearless

final class RuntimeProviderAsyncLifecycleTests: XCTestCase {
    func testTimeoutRemovesWaiterAndLateSnapshotCannotResumeItAgain() async throws {
        let timer = RuntimeProviderManualTimeout(); let fixture =
            RuntimeProviderLifecycleFixture(timeoutScheduler: timer)
        let attempt = RuntimeProviderAsyncAttempt { try await fixture.provider.fetchCoderFactory() }
        defer { attempt.cancel(); fixture.provider.cleanup() }
        await fulfillment(of: [timer.scheduled], timeout: 2)
        XCTAssertEqual(fixture.provider.pendingRequests.count, 1)
        XCTAssertEqual(timer.requestedDelays, [10])
        timer.fire()
        await fulfillment(of: [attempt.finished], timeout: 2)
        XCTAssertThrowsError(try attempt.value()) { XCTAssertTrue($0 is fearless.RuntimeProviderError) }
        XCTAssertTrue(fixture.provider.pendingRequests.isEmpty)
        XCTAssertEqual(timer.cancellationCount, 1)
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 11))
        fixture.provider.setup(); fixture.queue.complete(at: 0)
        timer.fire()
        let current = try await fixture.provider.fetchCoderFactory()
        XCTAssertEqual(current.specVersion, 11)
        XCTAssertEqual(fixture.events.events.count, 1)
    }

    func testCancellationRemovesWaiterAndCancelsTimeoutBeforeAnyBuild() async {
        let timer = RuntimeProviderManualTimeout(); let fixture =
            RuntimeProviderLifecycleFixture(timeoutScheduler: timer)
        let attempt = RuntimeProviderAsyncAttempt { try await fixture.provider.fetchCoderFactory() }
        defer { attempt.cancel(); fixture.provider.cleanup() }
        await fulfillment(of: [timer.scheduled], timeout: 2)
        attempt.cancel()
        await fulfillment(of: [attempt.finished], timeout: 2)
        XCTAssertThrowsError(try attempt.value()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertTrue(fixture.provider.pendingRequests.isEmpty)
        XCTAssertEqual(timer.cancellationCount, 1)
        timer.fire()
        XCTAssertTrue(fixture.queue.submitted.isEmpty)
    }

    func testSnapshotBeforeTimeoutKeepsExactCoderAfterLateTimeoutDelivery() async throws {
        let timer = RuntimeProviderManualTimeout(); let fixture =
            RuntimeProviderLifecycleFixture(timeoutScheduler: timer)
        let attempt = RuntimeProviderAsyncAttempt { try await fixture.provider.fetchCoderFactory() }
        defer { attempt.cancel(); fixture.provider.cleanup() }
        await fulfillment(of: [timer.scheduled], timeout: 2)
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 23, txVersion: 27))
        fixture.provider.setup(); fixture.queue.complete(at: 0)
        await fulfillment(of: [attempt.finished], timeout: 2)
        timer.fire(); timer.fire()
        let coder = try attempt.value()
        XCTAssertEqual(coder.specVersion, 23)
        XCTAssertEqual(coder.txVersion, 27)
        XCTAssertTrue(fixture.provider.pendingRequests.isEmpty)
        XCTAssertEqual(timer.cancellationCount, 1)
    }

    func testTimeoutAndSnapshotRaceCompleteExactlyOneOutcomeWithoutLeakingWaiter() async throws {
        let timer = RuntimeProviderManualTimeout(); let fixture =
            RuntimeProviderLifecycleFixture(timeoutScheduler: timer)
        let attempt = RuntimeProviderAsyncAttempt { try await fixture.provider.fetchCoderFactory() }
        defer { attempt.cancel(); fixture.provider.cleanup() }
        await fulfillment(of: [timer.scheduled], timeout: 2)
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 31))
        fixture.provider.setup()
        let complete = try XCTUnwrap(fixture.queue.finishWork(at: 0))
        let contenders = DispatchGroup()
        contenders.enter(); DispatchQueue.global().async { timer.fire(); contenders.leave() }
        contenders.enter(); DispatchQueue.global().async { complete(); contenders.leave() }
        await fulfillment(of: [attempt.finished], timeout: 2)
        XCTAssertEqual(contenders.wait(timeout: .now() + 2), .success)
        do {
            let coder = try attempt.value()
            XCTAssertEqual(coder.specVersion, 31)
        } catch {
            XCTAssertTrue(error is fearless.RuntimeProviderError)
        }
        XCTAssertTrue(fixture.provider.pendingRequests.isEmpty)
        XCTAssertEqual(fixture.provider.runtimeSnapshot?.specVersion, 31)
        XCTAssertEqual(timer.cancellationCount, 1)
    }

    func testOperationCreatedBeforeProviderReleaseFailsInsteadOfHanging() async throws {
        var fixture: RuntimeProviderLifecycleFixture? = RuntimeProviderLifecycleFixture()
        weak var provider = fixture?.provider
        let operation = try XCTUnwrap(fixture?.provider.fetchCoderFactoryOperation())
        fixture = nil
        XCTAssertNil(provider)
        let finished = expectation(description: "Ownerless runtime operation failed")
        operation.completionBlock = { finished.fulfill() }
        operation.start()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertTrue(operation.isFinished)
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get()) {
            XCTAssertTrue($0 is fearless.RuntimeProviderError)
        }
    }

    func testReadySnapshotCancellationReturnsBeforeOperationCompletion() async throws {
        let fixture = RuntimeProviderLifecycleFixture(); let admitted = expectation(description: "Snapshot enqueued")
        fixture.queue.onEnqueue = { admitted.fulfill() }
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 41))
        let attempt = RuntimeProviderAsyncAttempt { try await fixture.provider.readySnapshot() }
        defer { attempt.cancel(); fixture.provider.cleanup() }
        await fulfillment(of: [admitted], timeout: 2)
        attempt.cancel()
        await fulfillment(of: [attempt.finished], timeout: 2)
        XCTAssertThrowsError(try attempt.value()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(fixture.queue.submitted.first?.isCancelled, true)
        XCTAssertNil(fixture.provider.currentWrapper)
        fixture.queue.complete(at: 0)
        XCTAssertNil(fixture.provider.runtimeSnapshot)
        XCTAssertTrue(fixture.events.events.isEmpty)
    }

    func testReadySnapshotCleanupReleasesRequestWithoutWaitingForCancelledWork() async throws {
        let fixture = RuntimeProviderLifecycleFixture(); let admitted = expectation(description: "Snapshot enqueued")
        fixture.queue.onEnqueue = { admitted.fulfill() }
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 43))
        let attempt = RuntimeProviderAsyncAttempt { try await fixture.provider.readySnapshot() }
        defer { attempt.cancel(); fixture.provider.cleanup() }
        await fulfillment(of: [admitted], timeout: 2)
        fixture.provider.cleanup()
        await fulfillment(of: [attempt.finished], timeout: 2)
        XCTAssertThrowsError(try attempt.value()) { XCTAssertTrue($0 is fearless.RuntimeProviderError) }
        fixture.queue.complete(at: 0)
        XCTAssertNil(fixture.provider.runtimeSnapshot)
        XCTAssertTrue(fixture.events.events.isEmpty)
    }

    func testSynchronousReadyObserverCanReadAndCleanUpWithoutProviderLock() async throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.queue.completesSynchronously = true
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 47))
        let observed = expectation(description: "Observer received unlocked snapshot")
        let lock = NSLock(); var observedVersion: UInt32?
        fixture.events.onReady = {
            let version = fixture.provider.mutationAuthorizationSpecVersion
            lock.withLock { observedVersion = version }
            // This nonblocking check also keeps a regressed lock-owning callback from deadlocking teardown.
            if version != nil {
                fixture.provider.cleanup()
            }
            observed.fulfill()
        }
        let attempt = RuntimeProviderAsyncAttempt { try await fixture.provider.readySnapshot() }
        defer { fixture.events.onReady = nil; attempt.cancel(); fixture.provider.cleanup() }
        await fulfillment(of: [observed, attempt.finished], timeout: 2)
        XCTAssertEqual(lock.withLock { observedVersion }, 47)
        XCTAssertNil(fixture.provider.runtimeSnapshot)
        XCTAssertNil(fixture.provider.currentWrapper)
        XCTAssertThrowsError(try attempt.value()) { XCTAssertTrue($0 is fearless.RuntimeProviderError) }
    }
}
