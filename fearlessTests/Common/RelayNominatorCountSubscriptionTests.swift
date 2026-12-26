import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class RelayNominatorCountSubscriptionTests: XCTestCase {
    func testRequestedIdentityAndMainQueueObserverOptionsArePreserved() throws {
        let harness = RelaySubscriptionHarness()
        XCTAssertNotNil(
            harness
                .subscribeToCounterForNominators(for: RelaySubscriptionHarness.asset.chain.chainId)
        )
        let provider = harness.factory.nominatorCount
        XCTAssertTrue(provider.observer === harness)
        XCTAssertTrue(provider.queue === DispatchQueue.main)
        XCTAssertEqual(provider.options?.alwaysNotifyOnRefresh, false)
        XCTAssertEqual(provider.options?.waitsInProgressSyncOnAdd, false)
        XCTAssertEqual(harness.factory.requests.count, 1)
        let request = try XCTUnwrap(harness.factory.requests.first)
        XCTAssertEqual(request.kind, "NominatorCount")
        XCTAssertEqual(request.account, nil)
        XCTAssertEqual(request.chain, RelaySubscriptionHarness.asset.chain.chainId)
    }

    func testLatestDecodedValueIsDeliveredWithOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeToCounterForNominators(for: RelaySubscriptionHarness.asset.chain.chainId)
        let first = try RelaySubscriptionHarness.decode(fearless.StringScaleMapper<UInt32>.self, "\"1\"")
        let second = try RelaySubscriptionHarness.decode(fearless.StringScaleMapper<UInt32>.self, "\"27\"")
        harness.factory.nominatorCount.update?([
            .insert(newItem: DecodedU32(identifier: "storage", item: first)),
            .update(newItem: DecodedU32(identifier: "storage", item: second))
        ])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertEqual(event.value as? UInt32, second.value)
        XCTAssertEqual(event.account, nil)
        XCTAssertEqual(event.chain, RelaySubscriptionHarness.asset.chain.chainId)
        XCTAssertNil(event.error)
    }

    func testDeletionClearsPreviouslyDeliveredValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeToCounterForNominators(for: RelaySubscriptionHarness.asset.chain.chainId)
        let value = try RelaySubscriptionHarness.decode(fearless.StringScaleMapper<UInt32>.self, "\"1\"")
        harness.factory.nominatorCount
            .update?([.insert(newItem: DecodedU32(identifier: "storage", item: value))])
        harness.factory.nominatorCount.update?([.delete(deletedIdentifier: "storage")])
        XCTAssertEqual(harness.events.count, 2)
        XCTAssertNil(harness.events.last?.value)
        XCTAssertNil(harness.events.last?.error)
    }

    func testEmptyChangeBatchDeliversAnAbsentValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeToCounterForNominators(for: RelaySubscriptionHarness.asset.chain.chainId)
        harness.factory.nominatorCount.update?([])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertNil(event.value)
        XCTAssertNil(event.error)
    }

    func testProviderFailurePreservesErrorAndOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeToCounterForNominators(for: RelaySubscriptionHarness.asset.chain.chainId)
        let failure = NSError(domain: "relay-provider", code: 42)
        harness.factory.nominatorCount.failure?(failure)
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertEqual(event.error as NSError?, failure)
        XCTAssertEqual(event.account, nil)
        XCTAssertEqual(event.chain, RelaySubscriptionHarness.asset.chain.chainId)
        XCTAssertNil(event.value)
    }

    func testFactoryFailureDoesNotAttachAnObserver() {
        let harness = RelaySubscriptionHarness()
        harness.factory.error = NSError(domain: "relay-factory", code: 7)
        XCTAssertNil(
            harness
                .subscribeToCounterForNominators(for: RelaySubscriptionHarness.asset.chain.chainId)
        )
        XCTAssertNil(harness.factory.nominatorCount.observer)
        XCTAssertNil(harness.factory.nominatorCount.update)
        XCTAssertTrue(harness.events.isEmpty)
    }

    func testRetainedProviderCallbacksDoNotRetainTheSubscriber() {
        let factory = RelaySubscriptionFactorySpy()
        var harness: RelaySubscriptionHarness? = RelaySubscriptionHarness(factory: factory)
        weak var weakHarness = harness
        var deliveries = 0
        harness?.onEvent = { deliveries += 1 }
        _ = harness?.subscribeToCounterForNominators(for: RelaySubscriptionHarness.asset.chain.chainId)
        harness = nil
        XCTAssertNil(weakHarness)
        factory.nominatorCount.update?([])
        factory.nominatorCount.failure?(NSError(domain: "late delivery", code: 1))
        XCTAssertEqual(deliveries, 0)
    }
}
