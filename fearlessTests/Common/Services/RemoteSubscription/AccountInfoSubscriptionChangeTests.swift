import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class AccountInfoSubscriptionChangeTests: AccountInfoSubscriptionCase {
    func testRepeatedChainUpdateDoesNotLeakDuplicateSubscription() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain])
        try await f.deliver([.update(newItem: chain), .update(newItem: chain)])
        XCTAssertEqual(f.substrate.attachments.count, 1)
        XCTAssertTrue(f.substrate.detachments.isEmpty)
    }

    func testDeletingAChainDetachesItsAssetsWithoutTouchingOtherChains() async throws {
        let f = fixture()
        let removed = AccountInfoSubscriptionFixture.chain("removed", assets: ["0", "1"])
        let retained = AccountInfoSubscriptionFixture.chain("retained")
        try await f.start([removed, retained])
        let expected = Set(f.substrate.attachments.filter { $0.asset.chain.chainId == "removed" }.map { $0.asset.uniqueKey(accountId: $0.account) })
        try await f.deliver([.delete(deletedIdentifier: removed.chainId)])
        XCTAssertEqual(Set(f.substrate.detachments.map(\.key)), expected)
        XCTAssertEqual(f.substrate.detachments.count, 2)
    }

    func testDeletedChainCannotBeResurrectedByWalletChange() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain])
        try await f.deliver([.delete(deletedIdentifier: chain.chainId)])
        try XCTUnwrap(f.service).update(selectedMetaAccount: AccountInfoSubscriptionFixture.wallet(byte: 0x22))
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.attachments.count, 1)
        XCTAssertEqual(f.substrate.detachments.count, 1)
    }

    func testUnavailableChainUpdateDoesNotAttach() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain], available: [])
        try await f.deliver([.update(newItem: chain)])
        XCTAssertTrue(f.substrate.attachments.isEmpty)
    }

    func testWalletChangeDoesNotSubscribeUnavailableCachedChain() async throws {
        let f = fixture()
        try await f.start([AccountInfoSubscriptionFixture.chain()], available: [])
        try XCTUnwrap(f.service).update(selectedMetaAccount: AccountInfoSubscriptionFixture.wallet(byte: 0x22))
        await f.tasks.drain()
        XCTAssertTrue(f.substrate.attachments.isEmpty)
    }

    func testRemovingAssetDetachesOnlyThatAssetAndKeepsCachedChainCurrent() async throws {
        let f = fixture()
        let original = AccountInfoSubscriptionFixture.chain(assets: ["0", "1"])
        let replacement = AccountInfoSubscriptionFixture.chain(assets: ["0"])
        try await f.start([original])
        let removed = try XCTUnwrap(f.substrate.attachments.first { $0.asset.asset.id == "1" })
        try await f.deliver([.update(newItem: replacement)])
        XCTAssertEqual(f.substrate.detachments.map(\.key), [removed.asset.uniqueKey(accountId: removed.account)])
        XCTAssertEqual(f.substrate.attachments.count, 2)
        try XCTUnwrap(f.service).update(selectedMetaAccount: AccountInfoSubscriptionFixture.wallet(byte: 0x22))
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.attachments.count, 3)
        XCTAssertEqual(f.substrate.attachments.last?.asset.asset.id, "0")
    }

    func testAddingAssetSubscribesOnlyNewAssetAndUpdatesWalletChangeCache() async throws {
        let f = fixture()
        try await f.start([AccountInfoSubscriptionFixture.chain()])
        try await f.deliver([.update(newItem: AccountInfoSubscriptionFixture.chain(assets: ["0", "1"]))])
        XCTAssertEqual(f.substrate.attachments.count, 2)
        try XCTUnwrap(f.service).update(selectedMetaAccount: AccountInfoSubscriptionFixture.wallet(byte: 0x22))
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.attachments.count, 4)
        XCTAssertEqual(Set(f.substrate.attachments.suffix(2).map { $0.asset.asset.id }), ["0", "1"])
    }

    func testWalletChangeDetachesOldAccountAndAttachesNewExactAccount() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain])
        let old = try XCTUnwrap(f.substrate.attachments.first)
        let wallet = AccountInfoSubscriptionFixture.wallet(byte: 0x22)
        try XCTUnwrap(f.service).update(selectedMetaAccount: wallet)
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.detachments.map(\.key), [old.asset.uniqueKey(accountId: old.account)])
        XCTAssertEqual(f.substrate.attachments.last?.account, wallet.fetch(for: chain.accountRequest())?.accountId)
        XCTAssertEqual(f.service?.selectedMetaAccount, wallet)
    }

    func testRuntimeRefreshDetachesThenPublishesOnlyAfterReplacementSubscriptionSucceeds() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain])
        try XCTUnwrap(f.service).processRuntimeSnapshorReady(event: RuntimeSnapshotReady(chainModel: chain))
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.detachments.map(\.id), ["subscription-1"])
        XCTAssertEqual(f.substrate.attachments.count, 2)
        XCTAssertTrue(f.events.events.isEmpty)
        try XCTUnwrap(f.substrate.attachments.last?.callback)(.success(()))
        let event = try XCTUnwrap(f.events.events.last as? WalletRemoteSubscriptionWasUpdatedEvent)
        XCTAssertEqual(event.chainAsset.chain.chainId, chain.chainId)
        XCTAssertEqual(f.events.events.count, 1)
    }

    func testFailedDetachPreservesTheSubscriptionForTheNextRefresh() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain])
        let service = try XCTUnwrap(f.service)
        let ready = RuntimeSnapshotReady(chainModel: chain)
        f.substrate.detachError = NSError(domain: "subscription-fixture", code: 1)
        service.processRuntimeSnapshorReady(event: ready)
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.attachments.count, 1)
        XCTAssertTrue(f.events.events.isEmpty)

        f.substrate.detachError = nil
        service.processRuntimeSnapshorReady(event: ready)
        await f.tasks.drain()
        XCTAssertEqual(f.substrate.detachments.map(\.id), ["subscription-1", "subscription-1"])
        XCTAssertEqual(f.substrate.attachments.count, 2)
    }

    func testFailedReplacementSubscriptionDoesNotPublishSuccessEvent() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain])
        try XCTUnwrap(f.service).processChainsUpdated(event: ChainsUpdatedEvent(updatedChains: [chain]))
        await f.tasks.drain()
        try XCTUnwrap(f.substrate.attachments.last?.callback)(.failure(NSError(domain: "subscription-fixture", code: 1)))
        XCTAssertTrue(f.events.events.isEmpty)
        XCTAssertEqual(f.substrate.attachments.count, 2)
    }
}
