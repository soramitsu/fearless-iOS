import RobinHood
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif
import XCTest
@testable import fearless

final class RewardIssuanceOwnershipTests: XCTestCase {
    private func checkObsoleteDecoding(restart: Bool, failure: Bool) throws {
        let fixture = try InflationStorageFixture()
        let old = HeldRewardRuntime.Gate(error: failure ? NSError(domain: "obsolete coder", code: 1) : nil)
        let current = HeldRewardRuntime.Gate()
        defer { old.release(); current.release() }
        fixture.registry.runtimeOverride = HeldRewardRuntime(
            underlying: fixture.registry.runtime, gates: [old, current]
        )
        try fixture.storeIssuance("1000"); fixture.service.setup()
        XCTAssertEqual(XCTWaiter.wait(for: [old.started], timeout: 2), .completed)
        try waitForActiveStorageSubscription(fixture)
        if restart {
            fixture.service.throttle()
        }
        try fixture.storeIssuance("2000")
        if restart {
            fixture.service.setup()
        }
        XCTAssertEqual(XCTWaiter.wait(for: [current.started], timeout: 2), .completed)

        let operation = fixture.service.fetchCalculatorOperation()
        let completed = expectation(description: "latest issuance completes calculator")
        let unchanged = expectation(description: "old decoder cannot complete latest request")
        unchanged.isInverted = true
        operation.completionBlock = { completed.fulfill(); unchanged.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        old.release()
        XCTAssertEqual(XCTWaiter.wait(for: [unchanged], timeout: 0.1), .completed)
        current.release()
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
        try RewardEngineFixture.assertRate(fixture.earnings(XCTUnwrap(operation.result).get()), 18)
    }

    private func waitForActiveStorageSubscription(_ fixture: InflationStorageFixture) throws {
        // This same-provider callback observes its own atomic snapshot boundary
        // before a replacement storage write can occur.
        let provider = try XCTUnwrap(fixture.provider.storageProviders.last)
        let observer = NSObject()
        let ready = expectation(description: "issuance change subscription is active")
        var receivedInitial = false
        provider.addObserver(
            observer, deliverOn: .main,
            executing: { _ in
                if !receivedInitial {
                    receivedInitial = true; ready.fulfill()
                }
            },
            failing: { XCTFail("Storage readiness observation failed: \($0)") }
        )
        defer { provider.removeObserver(observer) }
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 2), .completed)
    }

    func testEarlierSuccessfulDecoderCannotCompleteRestartedRequest() throws {
        try checkObsoleteDecoding(restart: true, failure: false)
    }

    func testEarlierFailedDecoderCannotCompleteRestartedRequest() throws {
        try checkObsoleteDecoding(restart: true, failure: true)
    }

    func testEarlierSuccessfulDecoderCannotReplaceNewerIssuance() throws {
        try checkObsoleteDecoding(restart: false, failure: false)
    }

    func testEarlierFailedDecoderCannotInvalidateNewerIssuance() throws {
        try checkObsoleteDecoding(restart: false, failure: true)
    }

    private func requestWaitingForIssuance(_ fixture: InflationStorageFixture) throws {
        let operation = fixture.service.fetchCalculatorOperation()
        let completed = expectation(description: "new issuance completes the request")
        let pending = expectation(description: "missing issuance must not return a stale estimate")
        pending.isInverted = true
        operation.completionBlock = { completed.fulfill(); pending.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        XCTAssertEqual(XCTWaiter.wait(for: [pending], timeout: 0.1), .completed)
        try fixture.storeIssuance("2000")
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
        try RewardEngineFixture.assertRate(fixture.earnings(XCTUnwrap(operation.result).get()), 18)
    }

    func testInitialMissingIssuanceWaitsAndRecoversWhenStorageArrives() throws {
        let fixture = try InflationStorageFixture(); fixture.service.setup()
        let subscribed = expectation(description: "initial empty subscription")
        fixture.provider.whenSubscriptionsReach(1) { subscribed.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [subscribed], timeout: 2), .completed)
        try requestWaitingForIssuance(fixture)
    }

    func testDeletedIssuanceInvalidatesCachedEstimateAndRecoversOnReplacement() throws {
        let fixture = try InflationStorageFixture(); try fixture.storeIssuance("1000")
        fixture.service.setup(); _ = try fixture.calculator()
        let deleted = expectation(description: "real storage observable published deletion")
        let ready = expectation(description: "storage observer received its initial issuance")
        var receivedInitial = false
        // The calculator confirms this provider is already observing storage changes.
        // Every observer now installs its snapshot boundary before publishing its cache.
        let observer = try XCTUnwrap(fixture.provider.storageProviders.last)
        observer.addObserver(
            self,
            deliverOn: .main,
            executing: { changes in
                if !receivedInitial,
                   changes.contains(where: {
                       if case .insert = $0 {
                           return true
                       }; return false
                   }) {
                    receivedInitial = true
                    ready.fulfill()
                }
                if changes.contains(where: {
                    if case .delete = $0 {
                        return true
                    }; return false
                }) {
                    deleted.fulfill()
                }
            },
            failing: { XCTFail("Storage observation failed: \($0)") }
        )
        defer { observer.removeObserver(self) }
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 2), .completed)
        let repository: CoreDataRepository<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem> =
            fixture.facade.createRepository()
        let deletion = repository.saveOperation({ [] }, { [fixture.key] })
        OperationQueue().addOperations([deletion], waitUntilFinished: true)
        _ = try XCTUnwrap(deletion.result).get()
        XCTAssertEqual(XCTWaiter.wait(for: [deleted], timeout: 2), .completed)
        try requestWaitingForIssuance(fixture)
    }
}
