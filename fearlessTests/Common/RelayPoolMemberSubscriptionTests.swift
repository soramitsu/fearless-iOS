import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class RelayPoolMemberSubscriptionTests: XCTestCase {
    func testRequestedIdentityAndMainQueueObserverOptionsArePreserved() throws {
        let harness = RelaySubscriptionHarness()
        XCTAssertNotNil(harness.subscribeToPoolMembers(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        ))
        let provider = harness.factory.poolMember
        XCTAssertTrue(provider.observer === harness)
        XCTAssertTrue(provider.queue === DispatchQueue.main)
        XCTAssertEqual(provider.options?.alwaysNotifyOnRefresh, false)
        XCTAssertEqual(provider.options?.waitsInProgressSyncOnAdd, false)
        XCTAssertEqual(harness.factory.requests.count, 1)
        let request = try XCTUnwrap(harness.factory.requests.first)
        XCTAssertEqual(request.kind, "PoolMember")
        XCTAssertEqual(request.account, RelaySubscriptionHarness.account)
        XCTAssertEqual(request.chain, RelaySubscriptionHarness.asset.chain.chainId)
    }

    func testLatestDecodedValueIsDeliveredWithOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeToPoolMembers(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        let first = try RelaySubscriptionHarness.decode(
            StakingPoolMember.self,
            "{\"poolId\":\"1\",\"points\":\"100\",\"lastRecordedRewardCounter\":\"0\",\"unbondingEras\":[]}"
        )
        let second = try RelaySubscriptionHarness.decode(
            StakingPoolMember.self,
            "{\"poolId\":\"7\",\"points\":\"200\",\"lastRecordedRewardCounter\":\"4\",\"unbondingEras\":[]}"
        )
        harness.factory.poolMember.update?([
            .insert(newItem: DecodedPoolMember(identifier: "storage", item: first)),
            .update(newItem: DecodedPoolMember(identifier: "storage", item: second))
        ])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertEqual(event.value as? StakingPoolMember, second)
        XCTAssertEqual(event.account, RelaySubscriptionHarness.account)
        XCTAssertEqual(event.chain, RelaySubscriptionHarness.asset.chain.chainId)
        XCTAssertNil(event.error)
    }

    func testDeletionClearsPreviouslyDeliveredValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeToPoolMembers(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        let value = try RelaySubscriptionHarness.decode(
            StakingPoolMember.self,
            "{\"poolId\":\"1\",\"points\":\"100\",\"lastRecordedRewardCounter\":\"0\",\"unbondingEras\":[]}"
        )
        harness.factory.poolMember
            .update?([.insert(newItem: DecodedPoolMember(identifier: "storage", item: value))])
        harness.factory.poolMember.update?([.delete(deletedIdentifier: "storage")])
        XCTAssertEqual(harness.events.count, 2)
        XCTAssertNil(harness.events.last?.value)
        XCTAssertNil(harness.events.last?.error)
    }

    func testEmptyChangeBatchDeliversAnAbsentValue() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeToPoolMembers(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        harness.factory.poolMember.update?([])
        XCTAssertEqual(harness.events.count, 1)
        let event = try XCTUnwrap(harness.events.first)
        XCTAssertNil(event.value)
        XCTAssertNil(event.error)
    }

    func testProviderFailurePreservesErrorAndOriginalContext() throws {
        let harness = RelaySubscriptionHarness()
        _ = harness.subscribeToPoolMembers(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        let failure = NSError(domain: "relay-provider", code: 42)
        harness.factory.poolMember.failure?(failure)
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
        XCTAssertNil(harness.subscribeToPoolMembers(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        ))
        XCTAssertNil(harness.factory.poolMember.observer)
        XCTAssertNil(harness.factory.poolMember.update)
        XCTAssertTrue(harness.events.isEmpty)
    }

    func testRetainedProviderCallbacksDoNotRetainTheSubscriber() {
        let factory = RelaySubscriptionFactorySpy()
        var harness: RelaySubscriptionHarness? = RelaySubscriptionHarness(factory: factory)
        weak var weakHarness = harness
        var deliveries = 0
        harness?.onEvent = { deliveries += 1 }
        _ = harness?.subscribeToPoolMembers(
            for: RelaySubscriptionHarness.account,
            chainAsset: RelaySubscriptionHarness.asset
        )
        harness = nil
        XCTAssertNil(weakHarness)
        factory.poolMember.update?([])
        factory.poolMember.failure?(NSError(domain: "late delivery", code: 1))
        XCTAssertEqual(deliveries, 0)
    }
}
