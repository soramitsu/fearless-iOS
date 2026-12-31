import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class RelayPayeeSubscriptionTests: XCTestCase {
    func testRequestedIdentityAndMainQueueObserverOptionsArePreserved() throws {
        let harness = RelaySubscriptionHarness()
        XCTAssertNotNil(
            harness
                .subscribePayee(
                    for: RelaySubscriptionHarness.account,
                    chainAsset: RelaySubscriptionHarness.asset
                )
        )
        let provider = harness.factory.payee
        XCTAssertTrue(provider.observer === harness)
        XCTAssertTrue(provider.queue === DispatchQueue.main)
        XCTAssertEqual(provider.options?.alwaysNotifyOnRefresh, false)
        XCTAssertEqual(provider.options?.waitsInProgressSyncOnAdd, false)
        XCTAssertEqual(harness.factory.requests.count, 1)
        let request = try XCTUnwrap(harness.factory.requests.first)
        XCTAssertEqual(request.kind, "Payee")
        XCTAssertEqual(request.account, RelaySubscriptionHarness.account)
        XCTAssertEqual(request.chain, RelaySubscriptionHarness.asset.chain.chainId)
    }

    func testLatestDecodedValueIsDeliveredWithOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribePayee(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        let first = try RelaySubscriptionHarness.decode(RewardDestinationArg.self, "[\"Staked\"]")
        let second = try RelaySubscriptionHarness.decode(RewardDestinationArg.self, "[\"Stash\"]")
        harness.factory.payee.update?([
            .insert(newItem: DecodedPayee(identifier: "storage", item: first)),
            .update(newItem: DecodedPayee(identifier: "storage", item: second))
        ])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertEqual(event.value as? RewardDestinationArg, second)
        XCTAssertEqual(event.account, RelaySubscriptionHarness.account)
        XCTAssertEqual(event.chain, RelaySubscriptionHarness.asset.chain.chainId)
        XCTAssertNil(event.error)
    }

    func testDeletionClearsPreviouslyDeliveredValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribePayee(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        let value = try RelaySubscriptionHarness.decode(RewardDestinationArg.self, "[\"Staked\"]")
        harness.factory.payee.update?([.insert(newItem: DecodedPayee(identifier: "storage", item: value))])
        harness.factory.payee.update?([.delete(deletedIdentifier: "storage")])
        XCTAssertEqual(harness.events.count, 2)
        XCTAssertNil(harness.events.last?.value)
        XCTAssertNil(harness.events.last?.error)
    }

    func testEmptyChangeBatchDeliversAnAbsentValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribePayee(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        harness.factory.payee.update?([])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertNil(event.value)
        XCTAssertNil(event.error)
    }

    func testProviderFailurePreservesErrorAndOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribePayee(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        let failure = NSError(domain: "relay-provider", code: 42)
        harness.factory.payee.failure?(failure)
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
        XCTAssertNil(
            harness
                .subscribePayee(
                    for: RelaySubscriptionHarness.account,
                    chainAsset: RelaySubscriptionHarness.asset
                )
        )
        XCTAssertNil(harness.factory.payee.observer)
        XCTAssertNil(harness.factory.payee.update)
        XCTAssertTrue(harness.events.isEmpty)
    }

    func testRetainedProviderCallbacksDoNotRetainTheSubscriber() {
        let factory = RelaySubscriptionFactorySpy()
        var harness: RelaySubscriptionHarness? = RelaySubscriptionHarness(factory: factory)
        weak var weakHarness = harness
        var deliveries = 0
        harness?.onEvent = { deliveries += 1 }
        _ = harness?.subscribePayee(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        harness = nil
        XCTAssertNil(weakHarness)
        factory.payee.update?([])
        factory.payee.failure?(NSError(domain: "late delivery", code: 1))
        XCTAssertEqual(deliveries, 0)
    }
}
