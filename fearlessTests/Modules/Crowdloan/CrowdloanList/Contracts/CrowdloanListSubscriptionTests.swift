import XCTest
@testable import fearless

@MainActor
final class CrowdloanListSubscriptionTests: XCTestCase {
    func testSelectingAChainPublishesItAndSubscribesItsAssetsAndBlockNumber() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        XCTAssertEqual(try XCTUnwrap(fixture.output.chains.last).get().chainId, fixture.first.chainId)
        XCTAssertEqual(fixture.settings.value?.chainId, fixture.first.chainId)
        XCTAssertEqual(fixture.preferences.crowdloanChainId, fixture.first.chainId)
        XCTAssertEqual(fixture.balances.assets.count, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.balances.assets.first).map(\.chain.chainId), [fixture.first.chainId])
        XCTAssertEqual(fixture.remote.attachments.map { $0.0 }, [fixture.first.chainId])
        XCTAssertEqual(fixture.local.requests, [fixture.first.chainId])
        XCTAssertTrue(try XCTUnwrap(fixture.output.display.last).get().isEmpty)
    }

    func testMissingWalletAccountStopsSelectionBeforeSubscriptions() async throws {
        let fixture = try CrowdloanListReadFixture(hasAccount: false)
        await fixture.activate()
        assertCrowdloanListFailure(fixture.output.balances.last, matching: ChainAccountFetchingError.accountNotExists)
        XCTAssertTrue(fixture.output.chains.isEmpty)
        XCTAssertTrue(fixture.balances.assets.isEmpty)
        XCTAssertTrue(fixture.remote.attachments.isEmpty)
        XCTAssertTrue(fixture.local.requests.isEmpty)
        XCTAssertTrue(fixture.factory.requests.isEmpty)
    }

    func testMissingSelectionMakesRefreshFailAndOnlineTransitionsDoNothing() throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.interactor.refresh()
        fixture.interactor.becomeOnline()
        fixture.interactor.putOffline()
        assertCrowdloanListFailure(fixture.output.chains.last, matching: PersistentValueSettingsError.missingValue)
        XCTAssertTrue(fixture.remote.attachments.isEmpty)
        XCTAssertTrue(fixture.remote.detachments.isEmpty)
        XCTAssertTrue(fixture.manager.batches.isEmpty)
    }

    func testSelectingSameChainAndGoingOnlineAgainReuseSubscriptions() async throws {
        let fixture = try CrowdloanListReadFixture(display: true)
        await fixture.activate()
        let resets = fixture.balances.resets
        await fixture.activate()
        fixture.interactor.becomeOnline()
        XCTAssertEqual(fixture.output.chains.count, 1)
        XCTAssertEqual(fixture.balances.resets, resets)
        XCTAssertEqual(fixture.remote.attachments.count, 1)
        XCTAssertEqual(fixture.local.requests.count, 1)
        XCTAssertEqual(fixture.json.requests.count, 1)
    }

    func testChangingChainDetachesOldIdentityAndRemovesOldObservers() async throws {
        let fixture = try CrowdloanListReadFixture(display: true)
        await fixture.activate()
        let oldBlock = try XCTUnwrap(fixture.local.blocks[fixture.first.chainId])
        let url = try XCTUnwrap(fixture.first.externalApi?.crowdloans?.url)
        let display = try XCTUnwrap(fixture.json.providers[url])
        let oldId = try XCTUnwrap(fixture.remote.attachments.first?.1)
        await fixture.activate(fixture.second)
        XCTAssertEqual(fixture.remote.detachments.count, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.remote.detachments.first).0, oldId)
        XCTAssertEqual(try XCTUnwrap(fixture.remote.detachments.first).1, fixture.first.chainId)
        XCTAssertEqual(oldBlock.removals, 1)
        XCTAssertEqual(display.removals, 1)
        XCTAssertEqual(display.additions, 2)
        XCTAssertEqual(fixture.balances.resets, 2)
        XCTAssertEqual(fixture.remote.attachments.map { $0.0 }, [fixture.first.chainId, fixture.second.chainId])
        XCTAssertEqual(fixture.balances.assets.last?.map(\.chain.chainId), [fixture.second.chainId])
        XCTAssertEqual(fixture.settings.value?.chainId, fixture.second.chainId)
    }

    func testOfflineIsIdempotentAndReopeningReattachesWithANewIdentity() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        let block = try XCTUnwrap(fixture.local.blocks[fixture.first.chainId])
        let original = try XCTUnwrap(fixture.remote.attachments.first?.1)
        fixture.interactor.putOffline()
        fixture.interactor.putOffline()
        XCTAssertEqual(fixture.remote.detachments.count, 1)
        XCTAssertEqual(block.removals, 1)
        try await fixture.block()
        XCTAssertTrue(fixture.factory.requests.isEmpty)
        fixture.interactor.becomeOnline()
        XCTAssertEqual(fixture.remote.attachments.count, 2)
        XCTAssertNotEqual(fixture.remote.attachments.last?.1, original)
        XCTAssertEqual(block.additions, 2)
    }

    func testNilRemoteAttachmentIsRetriedWithoutDuplicatingLocalObservation() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.remote.returnNil = true
        await fixture.activate()
        XCTAssertNil(fixture.remote.attachments.first?.1)
        fixture.remote.returnNil = false
        fixture.interactor.becomeOnline()
        XCTAssertEqual(fixture.remote.attachments.count, 2)
        XCTAssertNotNil(fixture.remote.attachments.last?.1)
        XCTAssertEqual(fixture.local.requests.count, 1)
        XCTAssertEqual(fixture.local.blocks[fixture.first.chainId]?.additions, 1)
    }

    func testLocalProviderFailureCanRetryWithoutDuplicatingRemoteAttachment() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.local.error = fixture.error
        await fixture.activate()
        XCTAssertNil(fixture.local.blocks[fixture.first.chainId])
        fixture.local.error = nil
        fixture.interactor.becomeOnline()
        XCTAssertEqual(fixture.local.requests, [fixture.first.chainId, fixture.first.chainId])
        XCTAssertEqual(fixture.remote.attachments.count, 1)
        XCTAssertEqual(fixture.local.blocks[fixture.first.chainId]?.additions, 1)
    }

    func testReleasingInteractorDetachesTheActiveRemoteSubscription() async throws {
        var fixture: CrowdloanListReadFixture? = try CrowdloanListReadFixture()
        await fixture?.activate()
        let remote = try XCTUnwrap(fixture?.remote)
        let chainId = try XCTUnwrap(fixture?.first.chainId)
        let identifier = try XCTUnwrap(remote.attachments.first?.1)
        weak var interactor = fixture?.interactor
        fixture = nil
        XCTAssertNil(interactor)
        XCTAssertEqual(remote.detachments.count, 1)
        XCTAssertEqual(try XCTUnwrap(remote.detachments.first).0, identifier)
        XCTAssertEqual(try XCTUnwrap(remote.detachments.first).1, chainId)
    }

    /// Unexecuted regression hypothesis: canceled old work must not publish failure into the new selection.
    func testChangingChainCancelsPendingReadWithoutPublishingItsCancellation() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        try await fixture.block()
        let old = try XCTUnwrap(fixture.factory.requests.first)
        await fixture.activate(fixture.second)
        XCTAssertTrue(old.isCancelled)
        try await fixture.block(11, chain: fixture.second)
        XCTAssertEqual(fixture.factory.requests.count, 2)
        await fixture.run(self)
        XCTAssertEqual(fixture.output.projects.count, 1)
        XCTAssertEqual(fixture.output.contributions.count, 1)
        XCTAssertEqual(fixture.output.leases.count, 1)
        XCTAssertTrue(try XCTUnwrap(fixture.output.projects.last).get().isEmpty)
        XCTAssertEqual(fixture.settings.value?.chainId, fixture.second.chainId)
    }

    func testReturningToTheOriginalChainDoesNotAcceptItsCancelledRequest() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        try await fixture.block()
        let firstRequest = try XCTUnwrap(fixture.factory.requests.first)
        await fixture.activate(fixture.second)
        try await fixture.block(11, chain: fixture.second)
        let secondRequest = try XCTUnwrap(fixture.factory.requests.last)
        await fixture.activate(fixture.first)
        try await fixture.block(12)
        XCTAssertTrue(firstRequest.isCancelled)
        XCTAssertTrue(secondRequest.isCancelled)
        XCTAssertEqual(fixture.factory.requests.count, 3)
        await fixture.run(self)
        XCTAssertEqual(fixture.output.projects.count, 1)
        XCTAssertEqual(fixture.output.contributions.count, 1)
        XCTAssertEqual(fixture.output.leases.count, 1)
        XCTAssertTrue(try XCTUnwrap(fixture.output.projects.last).get().isEmpty)
        XCTAssertEqual(fixture.settings.value?.chainId, fixture.first.chainId)
    }
}
