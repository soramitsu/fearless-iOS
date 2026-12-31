import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class RelayActiveEraSubscriptionTests: XCTestCase {
    func testRequestedIdentityAndMainQueueObserverOptionsArePreserved() throws {
        let harness = RelaySubscriptionHarness()
        XCTAssertNotNil(harness.subscribeActiveEra(for: RelaySubscriptionHarness.asset.chain.chainId))
        let provider = harness.factory.activeEra
        XCTAssertTrue(provider.observer === harness)
        XCTAssertTrue(provider.queue === DispatchQueue.main)
        XCTAssertEqual(provider.options?.alwaysNotifyOnRefresh, false)
        XCTAssertEqual(provider.options?.waitsInProgressSyncOnAdd, false)
        XCTAssertEqual(harness.factory.requests.count, 1)
        let request = try XCTUnwrap(harness.factory.requests.first)
        XCTAssertEqual(request.kind, "ActiveEra")
        XCTAssertEqual(request.account, nil)
        XCTAssertEqual(request.chain, RelaySubscriptionHarness.asset.chain.chainId)
    }

    func testLatestDecodedValueIsDeliveredWithOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeActiveEra(for: RelaySubscriptionHarness.asset.chain.chainId)
        let first = try RelaySubscriptionHarness.decode(ActiveEraInfo.self, "{\"index\":\"1\"}")
        let second = try RelaySubscriptionHarness.decode(ActiveEraInfo.self, "{\"index\":\"9\"}")
        harness.factory.activeEra.update?([
            .insert(newItem: DecodedActiveEra(identifier: "storage", item: first)),
            .update(newItem: DecodedActiveEra(identifier: "storage", item: second))
        ])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertEqual(event.value as? ActiveEraInfo, second)
        XCTAssertEqual(event.account, nil)
        XCTAssertEqual(event.chain, RelaySubscriptionHarness.asset.chain.chainId)
        XCTAssertNil(event.error)
    }

    func testDeletionClearsPreviouslyDeliveredValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeActiveEra(for: RelaySubscriptionHarness.asset.chain.chainId)
        let value = try RelaySubscriptionHarness.decode(ActiveEraInfo.self, "{\"index\":\"1\"}")
        harness.factory.activeEra
            .update?([.insert(newItem: DecodedActiveEra(identifier: "storage", item: value))])
        harness.factory.activeEra.update?([.delete(deletedIdentifier: "storage")])
        XCTAssertEqual(harness.events.count, 2)
        XCTAssertNil(harness.events.last?.value)
        XCTAssertNil(harness.events.last?.error)
    }

    func testEmptyChangeBatchDeliversAnAbsentValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeActiveEra(for: RelaySubscriptionHarness.asset.chain.chainId)
        harness.factory.activeEra.update?([])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertNil(event.value)
        XCTAssertNil(event.error)
    }

    func testProviderFailurePreservesErrorAndOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeActiveEra(for: RelaySubscriptionHarness.asset.chain.chainId)
        let failure = NSError(domain: "relay-provider", code: 42)
        harness.factory.activeEra.failure?(failure)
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
        XCTAssertNil(harness.subscribeActiveEra(for: RelaySubscriptionHarness.asset.chain.chainId))
        XCTAssertNil(harness.factory.activeEra.observer)
        XCTAssertNil(harness.factory.activeEra.update)
        XCTAssertTrue(harness.events.isEmpty)
    }

    func testRetainedProviderCallbacksDoNotRetainTheSubscriber() {
        let factory = RelaySubscriptionFactorySpy()
        var harness: RelaySubscriptionHarness? = RelaySubscriptionHarness(factory: factory)
        weak var weakHarness = harness
        var deliveries = 0
        harness?.onEvent = { deliveries += 1 }
        _ = harness?.subscribeActiveEra(for: RelaySubscriptionHarness.asset.chain.chainId)
        harness = nil
        XCTAssertNil(weakHarness)
        factory.activeEra.update?([])
        factory.activeEra.failure?(NSError(domain: "late delivery", code: 1))
        XCTAssertEqual(deliveries, 0)
    }
}
