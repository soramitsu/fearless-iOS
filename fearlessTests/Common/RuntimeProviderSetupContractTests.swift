@testable import fearless
import XCTest

final class RuntimeProviderSetupContractTests: XCTestCase {
    func testColdSetupPassesExactInputsAndCoalescesPendingRequests() {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.provider.setup(); fixture.provider.setup(); fixture.provider.setupHot()
        XCTAssertEqual(fixture.cold.requests.count, 1)
        XCTAssertEqual(fixture.cold.requests.first?.types, fixture.types)
        XCTAssertEqual(fixture.cold.requests.first?.metadata, fixture.metadata)
        XCTAssertEqual(fixture.cold.requests.first?.paths, fixture.paths)
        XCTAssertTrue(fixture.hot.types.isEmpty)
        XCTAssertEqual(fixture.queue.submitted.count, 1)
        XCTAssertEqual(fixture.queue.hadCompletionWhenEnqueued, [true])
        XCTAssertTrue(fixture.events.observer === fixture.provider)
        XCTAssertNotNil(fixture.events.observerQueue)
    }

    func testColdSetupWithoutMetadataDoesNotInventSnapshot() {
        let fixture = RuntimeProviderLifecycleFixture(hasMetadata: false)
        fixture.provider.setup()
        XCTAssertTrue(fixture.cold.requests.isEmpty)
        XCTAssertTrue(fixture.queue.submitted.isEmpty)
        XCTAssertNil(fixture.provider.runtimeSnapshot)
    }

    func testColdAndHotSetupWithoutTypesDoNotEnqueueWork() {
        let fixture = RuntimeProviderLifecycleFixture(hasTypes: false)
        fixture.provider.setup(); fixture.provider.setupHot()
        XCTAssertTrue(fixture.cold.requests.isEmpty); XCTAssertTrue(fixture.hot.types.isEmpty)
        XCTAssertTrue(fixture.queue.submitted.isEmpty)
    }

    func testHotSetupPassesExactTypesAndPathsAndCoalesces() {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.provider.setupHot(); fixture.provider.setupHot(); fixture.provider.setup()
        XCTAssertEqual(fixture.hot.types, [fixture.types]); XCTAssertEqual(fixture.hot.paths, [fixture.paths])
        XCTAssertTrue(fixture.cold.requests.isEmpty)
        XCTAssertEqual(fixture.queue.submitted.count, 1)
    }

    func testHotSetupWithoutFactoryLeavesColdSetupAvailable() {
        let fixture = RuntimeProviderLifecycleFixture(hasHotFactory: false)
        fixture.provider.setupHot()
        XCTAssertTrue(fixture.queue.submitted.isEmpty)
        fixture.provider.setup()
        XCTAssertEqual(fixture.cold.requests.count, 1)
    }

    func testCleanupCancelsPendingBuildAndAllowsNewSetup() {
        let fixture = RuntimeProviderLifecycleFixture()
        fixture.provider.setup(); let first = fixture.queue.submitted[0]
        fixture.provider.cleanup()
        XCTAssertTrue(first.isCancelled); XCTAssertNil(fixture.provider.currentWrapper)
        XCTAssertNil(fixture.provider.runtimeSnapshot)
        XCTAssertNil(fixture.provider.mutationAuthorizationSpecVersion)
        fixture.provider.setup()
        XCTAssertEqual(fixture.cold.requests.count, 2)
        XCTAssertFalse(fixture.queue.submitted[1].isCancelled)
    }
}
