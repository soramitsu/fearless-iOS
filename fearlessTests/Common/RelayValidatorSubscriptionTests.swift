import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class RelayValidatorSubscriptionTests: XCTestCase {
    func testRequestedIdentityAndMainQueueObserverOptionsArePreserved() throws {
        let harness = RelaySubscriptionHarness()
        XCTAssertNotNil(harness.subscribeValidator(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        ))
        let provider = harness.factory.validator
        XCTAssertTrue(provider.observer === harness)
        XCTAssertTrue(provider.queue === DispatchQueue.main)
        XCTAssertEqual(provider.options?.alwaysNotifyOnRefresh, false)
        XCTAssertEqual(provider.options?.waitsInProgressSyncOnAdd, false)
        XCTAssertEqual(harness.factory.requests.count, 1)
        let request = try XCTUnwrap(harness.factory.requests.first)
        XCTAssertEqual(request.kind, "Validator")
        XCTAssertEqual(request.account, RelaySubscriptionHarness.account)
        XCTAssertEqual(request.chain, RelaySubscriptionHarness.asset.chain.chainId)
    }

    func testLatestDecodedValueIsDeliveredWithOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeValidator(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        let first = try RelaySubscriptionHarness.decode(
            ValidatorPrefs.self,
            "{\"commission\":\"0\",\"blocked\":false}"
        )
        let second = try RelaySubscriptionHarness.decode(
            ValidatorPrefs.self,
            "{\"commission\":\"100000000\",\"blocked\":true}"
        )
        harness.factory.validator.update?([
            .insert(newItem: DecodedValidator(identifier: "storage", item: first)),
            .update(newItem: DecodedValidator(identifier: "storage", item: second))
        ])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertEqual(event.value as? ValidatorPrefs, second)
        XCTAssertEqual(event.account, RelaySubscriptionHarness.account)
        XCTAssertEqual(event.chain, RelaySubscriptionHarness.asset.chain.chainId)
        XCTAssertNil(event.error)
    }

    func testDeletionClearsPreviouslyDeliveredValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeValidator(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        let value = try RelaySubscriptionHarness.decode(
            ValidatorPrefs.self,
            "{\"commission\":\"0\",\"blocked\":false}"
        )
        harness.factory.validator
            .update?([.insert(newItem: DecodedValidator(identifier: "storage", item: value))])
        harness.factory.validator.update?([.delete(deletedIdentifier: "storage")])
        XCTAssertEqual(harness.events.count, 2)
        XCTAssertNil(harness.events.last?.value)
        XCTAssertNil(harness.events.last?.error)
    }

    func testEmptyChangeBatchDeliversAnAbsentValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeValidator(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        harness.factory.validator.update?([])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertNil(event.value)
        XCTAssertNil(event.error)
    }

    func testProviderFailurePreservesErrorAndOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeValidator(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        let failure = NSError(domain: "relay-provider", code: 42)
        harness.factory.validator.failure?(failure)
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertEqual(event.error as NSError?, failure)
        XCTAssertEqual(event.account, RelaySubscriptionHarness.account)
        XCTAssertEqual(event.chain, RelaySubscriptionHarness.asset.chain.chainId)
        XCTAssertNil(event.value)
    }

    func testFactoryFailureDoesNotAttachAnObserver() {
        let harness = RelaySubscriptionHarness()
        harness.factory.error = NSError(domain: "relay-factory", code: 7)
        XCTAssertNil(harness.subscribeValidator(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        ))
        XCTAssertNil(harness.factory.validator.observer)
        XCTAssertNil(harness.factory.validator.update)
        XCTAssertTrue(harness.events.isEmpty)
    }

    func testRetainedProviderCallbacksDoNotRetainTheSubscriber() {
        let factory = RelaySubscriptionFactorySpy()
        var harness: RelaySubscriptionHarness? = RelaySubscriptionHarness(factory: factory)
        weak var weakHarness = harness
        var deliveries = 0
        harness?.onEvent = { deliveries += 1 }
        _ = harness?.subscribeValidator(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        harness = nil
        XCTAssertNil(weakHarness)
        factory.validator.update?([])
        factory.validator.failure?(NSError(domain: "late delivery", code: 1))
        XCTAssertEqual(deliveries, 0)
    }
}
