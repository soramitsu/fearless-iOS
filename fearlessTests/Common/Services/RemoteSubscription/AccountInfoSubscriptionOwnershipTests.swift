import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class AccountInfoSubscriptionOwnershipTests: AccountInfoSubscriptionCase {
    func testLateAttachmentAfterThrottleIsDetachedInsteadOfRetained() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        let started = expectation(description: "Remote attach started")
        f.substrate.configure(held: true, onAttach: { started.fulfill() })
        f.registry.available = [chain.chainId]
        try XCTUnwrap(f.service).setup()
        try XCTUnwrap(f.registry.delivery)([.insert(newItem: chain)])
        await fulfillment(of: [started], timeout: 3)
        try XCTUnwrap(f.service).throttle()
        f.substrate.releasePending()
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.detachments.map(\.id), ["subscription-1"])
    }

    func testConcurrentDuplicateUpdatesShareOnePendingAttachment() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        let started = expectation(description: "First remote attach started")
        f.substrate.configure(held: true, onAttach: { started.fulfill() })
        f.registry.available = [chain.chainId]
        try XCTUnwrap(f.service).setup()
        try XCTUnwrap(f.registry.delivery)([.insert(newItem: chain)])
        await fulfillment(of: [started], timeout: 3)
        f.substrate.configure(held: true)
        try XCTUnwrap(f.registry.delivery)([.update(newItem: chain), .update(newItem: chain)])
        f.substrate.releasePending()
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.attachments.count, 1)
    }

    func testLateOldWalletAttachmentIsDetachedAndCannotReplaceNewWalletSubscription() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        let started = expectation(description: "Old wallet attachment started")
        f.substrate.configure(held: true, onAttach: { started.fulfill() })
        f.registry.available = [chain.chainId]
        try XCTUnwrap(f.service).setup()
        try XCTUnwrap(f.registry.delivery)([.insert(newItem: chain)])
        await fulfillment(of: [started], timeout: 3)
        f.substrate.configure()
        let replacement = AccountInfoSubscriptionFixture.wallet(byte: 0x22)
        try XCTUnwrap(f.service).update(selectedMetaAccount: replacement)
        f.substrate.releasePending()
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.detachments.map(\.id), ["subscription-1"])
        XCTAssertEqual(f.substrate.attachments.count, 2)
        XCTAssertEqual(f.substrate.attachments.last?.account, replacement.fetch(for: chain.accountRequest())?.accountId)
    }

    func testLateAttachmentAfterChainDeletionIsDetachedAndCannotSurviveAsOrphan() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        let started = expectation(description: "Remote attach started")
        f.substrate.configure(held: true, onAttach: { started.fulfill() })
        f.registry.available = [chain.chainId]
        try XCTUnwrap(f.service).setup()
        try XCTUnwrap(f.registry.delivery)([.insert(newItem: chain)])
        await fulfillment(of: [started], timeout: 3)
        try XCTUnwrap(f.registry.delivery)([.delete(deletedIdentifier: chain.chainId)])
        f.substrate.releasePending()
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.detachments.map(\.id), ["subscription-1"])
    }

    func testCallbackFromPreviousRegistryLifecycleCannotResubscribeAfterRestart() async throws {
        let f = fixture()
        try await f.start([])
        let previousDelivery = try XCTUnwrap(f.registry.delivery)
        try XCTUnwrap(f.service).throttle()
        try await f.start([])
        let stale = AccountInfoSubscriptionFixture.chain("stale-chain")
        f.registry.available = [stale.chainId]
        previousDelivery([.insert(newItem: stale)])
        await f.tasks.drain()
        XCTAssertTrue(f.substrate.attachments.isEmpty)
    }

    func testReplacementCallbackFromOldWalletCannotPublishUpdateForNewWallet() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain])
        try XCTUnwrap(f.service).processRuntimeSnapshorReady(event: RuntimeSnapshotReady(chainModel: chain))
        await f.tasks.drain()
        let callback = try XCTUnwrap(f.substrate.attachments.last?.callback)
        try XCTUnwrap(f.service).update(selectedMetaAccount: AccountInfoSubscriptionFixture.wallet(byte: 0x22))
        await f.tasks.drain()
        callback(.success(()))
        XCTAssertTrue(f.events.events.isEmpty)
    }

    func testPendingAttachmentDoesNotRetainServiceAndDetachesAfterDeinitialization() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        let started = expectation(description: "Pending attachment started")
        f.substrate.configure(held: true, onAttach: { started.fulfill() })
        f.registry.available = [chain.chainId]
        try XCTUnwrap(f.service).setup()
        try XCTUnwrap(f.registry.delivery)([.insert(newItem: chain)])
        await fulfillment(of: [started], timeout: 3)
        weak var released = f.service
        f.service = nil
        XCTAssertNil(released)
        f.substrate.releasePending()
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.detachments.map(\.id), ["subscription-1"])
    }

    func testRuntimeAndChainEventsAfterThrottleCannotReattach() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain])
        try XCTUnwrap(f.service).throttle()
        try XCTUnwrap(f.service).processRuntimeSnapshorReady(event: RuntimeSnapshotReady(chainModel: chain))
        try XCTUnwrap(f.service).processChainsUpdated(event: ChainsUpdatedEvent(updatedChains: [chain]))
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.attachments.count, 1)
        XCTAssertEqual(f.substrate.detachments.map(\.id), ["subscription-1"])
        XCTAssertTrue(f.events.events.isEmpty)
    }
}
