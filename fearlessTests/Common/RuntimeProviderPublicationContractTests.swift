@testable import fearless
import XCTest

final class RuntimeProviderPublicationContractTests: XCTestCase {
    func testCurrentColdSnapshotPublishesExactVersionsAndChainEvent() throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 7, txVersion: 9))
        fixture.provider.setup()
        publish(fixture, at: 0)
        XCTAssertEqual(fixture.provider.runtimeSnapshot?.specVersion, 7)
        XCTAssertEqual(fixture.provider.runtimeSnapshot?.txVersion, 9)
        XCTAssertEqual(fixture.provider.mutationAuthorizationSpecVersion, 7)
        XCTAssertEqual(fixture.events.events.map(\.chainModel.chainId), [fixture.chain.chainId])
        XCTAssertNil(fixture.provider.currentWrapper)
    }

    func testCurrentHotSnapshotPublishesAndCleanupClearsIt() throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.hot.nextResult = try .success(fixture.snapshot(version: 4))
        fixture.provider.setupHot(); publish(fixture, at: 0)
        XCTAssertEqual(fixture.provider.runtimeSnapshot?.specVersion, 4)
        fixture.provider.cleanup()
        XCTAssertNil(fixture.provider.runtimeSnapshot)
        XCTAssertNil(fixture.provider.mutationAuthorizationSpecVersion)
    }

    func testFailedBuildCanRetryAndDoesNotPublishReadyEvent() throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.cold.nextResult = .failure(NSError(domain: "RuntimeSnapshot", code: 17))
        fixture.provider.setup(); fixture.queue.complete(at: 0)
        waitUntilFinished(fixture)
        XCTAssertTrue(fixture.events.events.isEmpty); XCTAssertNil(fixture.provider.runtimeSnapshot)
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 2))
        fixture.provider.setup(); publish(fixture, at: 1)
        XCTAssertEqual(fixture.provider.runtimeSnapshot?.specVersion, 2)
    }

    func testUnavailableSnapshotCanRetryAndDoesNotPublishReadyEvent() throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.provider.setup(); fixture.queue.complete(at: 0)
        waitUntilFinished(fixture)
        XCTAssertTrue(fixture.events.events.isEmpty); XCTAssertNil(fixture.provider.runtimeSnapshot)
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 2))
        fixture.provider.setup(); publish(fixture, at: 1)
        XCTAssertEqual(fixture.provider.runtimeSnapshot?.specVersion, 2)
    }

    func testCompletedWorkDeliveredAfterCleanupCannotRestoreSnapshot() throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 1))
        fixture.provider.setup()
        let delayed = try XCTUnwrap(fixture.queue.finishWork(at: 0))
        fixture.provider.cleanup()
        let stale = expectation(description: "No stale ready event after cleanup"); stale.isInverted = true
        fixture.events.onReady = { stale.fulfill() }
        delayed()
        wait(for: [stale], timeout: 1)
        fixture.events.onReady = nil
        XCTAssertNil(fixture.provider.runtimeSnapshot)
        XCTAssertNil(fixture.provider.mutationAuthorizationSpecVersion)
    }

    func testOlderCompletedWorkCannotOverwriteReplacementSnapshot() throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 1))
        fixture.provider.setup(); let delayed = try XCTUnwrap(fixture.queue.finishWork(at: 0))
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 2))
        fixture.provider.processRuntimeChainMetadataSyncCompleted(event: fixture.metadataEvent())
        publish(fixture, at: 1)
        let stale = expectation(description: "Only current generation publishes"); stale.isInverted = true
        fixture.events.onReady = { stale.fulfill() }
        delayed(); wait(for: [stale], timeout: 1); fixture.events.onReady = nil
        XCTAssertEqual(fixture.provider.runtimeSnapshot?.specVersion, 2)
        XCTAssertEqual(fixture.events.events.count, 1)
    }

    func testOlderFailureCannotClearReplacementBuild() throws {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.cold.nextResult = .failure(NSError(domain: "OldRuntime", code: 1))
        fixture.provider.setup(); let delayed = try XCTUnwrap(fixture.queue.finishWork(at: 0))
        fixture.cold.nextResult = try .success(fixture.snapshot(version: 2))
        fixture.provider.processRuntimeChainMetadataSyncCompleted(event: fixture.metadataEvent())
        let replacement = fixture.provider.currentWrapper
        delayed()
        let quiet = expectation(description: "Old failure does not publish"); quiet.isInverted = true
        fixture.events.onReady = { quiet.fulfill() }; wait(for: [quiet], timeout: 1)
        fixture.events.onReady = nil
        XCTAssertTrue(fixture.provider.currentWrapper === replacement)
        fixture.provider.setup()
        XCTAssertEqual(fixture.cold.requests.count, 2)
        publish(fixture, at: 1)
        XCTAssertEqual(fixture.provider.runtimeSnapshot?.specVersion, 2)
    }

    private func publish(_ fixture: RuntimeProviderLifecycleFixture, at index: Int) {
        let ready = expectation(description: "Current snapshot ready")
        fixture.events.onReady = { ready.fulfill() }
        fixture.queue.complete(at: index)
        wait(for: [ready], timeout: 2); fixture.events.onReady = nil
    }

    private func waitUntilFinished(_ fixture: RuntimeProviderLifecycleFixture) {
        let finished = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in fixture.provider.currentWrapper == nil }, object: nil
        )
        wait(for: [finished], timeout: 2)
    }
}
