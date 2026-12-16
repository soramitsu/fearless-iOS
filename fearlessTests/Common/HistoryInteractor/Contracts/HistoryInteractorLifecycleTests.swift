import XCTest
@testable import fearless

@MainActor
final class HistoryInteractorLifecycleTests: XCTestCase {
    func testNewTransactionEventReloadsAndReplacesTheFirstPage() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.events.notify(with: WalletNewTransactionInserted())
        XCTAssertEqual(try fixture.call().pagination, Pagination(count: 3))
        let updated = HistoryInteractorModels.page(["new-transfer", "fresh"])
        await(try fixture.call()).complete(.success(updated))
        XCTAssertEqual(fixture.sut.pages, [updated])
        XCTAssertEqual(fixture.output.deliveries.last?.reload, true)
    }

    func testAccountChangeRequestsTheNewAddressAndRejectsTheOldAccountsResponse() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.sut.reload()
        let replacement = HistoryInteractorModels.wallet(2)
        fixture.events.notify(with: SelectedAccountChanged(account: replacement))
        let newCall = try fixture.call(1)
        XCTAssertEqual(fixture.sut.selectedAccount.metaId, replacement.metaId)
        XCTAssertNotEqual(newCall.address, try fixture.call().address)
        let accountRequest = fixture.sut.chainAsset.chain.accountRequest()
        XCTAssertEqual(newCall.address, replacement.fetch(for: accountRequest)?.toAddress())
        let deliveries = fixture.output.deliveries.count
        await(try fixture.call()).complete(.success(HistoryInteractorModels.page(["old-account"])))
        XCTAssertEqual(fixture.output.deliveries.count, deliveries)
        let current = HistoryInteractorModels.page(["new-account"])
        await newCall.complete(.success(current))
        XCTAssertEqual(fixture.sut.pages, [current])
    }

    func testAccountChangeFailureDoesNotPresentThePreviousAccountsRowsAsCachedHistory() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.events.notify(with: SelectedAccountChanged(account: HistoryInteractorModels.wallet(2)))
        await(try fixture.call()).complete(.failure(HistoryInteractorFailure.page))
        XCTAssertEqual(fixture.output.failures, [false])
        XCTAssertTrue(fixture.sut.pages.flatMap { $0.transactions }.isEmpty)
    }

    func testSameChainAssetDoesNotRebuildDependenciesOrDiscardLoadedRows() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        let pages = fixture.sut.pages
        fixture.sut.chainAssetChanged(fixture.sut.chainAsset)
        XCTAssertEqual(fixture.dependencies.creations.count, 1)
        XCTAssertTrue(fixture.service.calls.isEmpty)
        XCTAssertEqual(fixture.sut.pages, pages)
    }

    func testChainAssetChangeUsesNewDependenciesAndRejectsTheOldChainResponse() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.sut.reload()
        let replacement = try fixture.prepareReplacement()
        let source = expectation(description: "Replacement provider registered the SUT and started refresh")
        replacement.source.onNextCall { source.fulfill() }
        let asset = try HistoryInteractorModels.chainAsset("replacement-chain", assetId: "7")
        fixture.sut.chainAssetChanged(asset)
        await fulfillment(of: [source], timeout: 3)
        await replacement.addWitness(in: self)
        XCTAssertEqual(fixture.dependencies.creations.count, 2)
        XCTAssertEqual(try fixture.call(1).chain, asset.chain)
        XCTAssertEqual(try fixture.call(1).asset, asset.asset)
        XCTAssertTrue(try fixture.call(1).filters.isEmpty)
        XCTAssertEqual(fixture.output.filterDeliveries.count, 2)
        XCTAssertTrue(try XCTUnwrap(fixture.output.filterDeliveries.last).isEmpty)
        let deliveries = fixture.output.deliveries.count
        await(try fixture.call()).complete(.success(HistoryInteractorModels.page(["old-chain"])))
        XCTAssertEqual(fixture.output.deliveries.count, deliveries)
        let current = HistoryInteractorModels.page(["new-chain"])
        await(try fixture.call(1)).complete(.success(current))
        XCTAssertEqual(fixture.sut.pages, [current])
        try await fixture.cache.refresh(.success(HistoryInteractorModels.page(["old-cache"])), in: self)
        XCTAssertEqual(fixture.sut.pages, [current])
    }

    func testMissingAccountReportsFailureInsteadOfLeavingReloadPermanentlyInProgress() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        let unavailableAccount = HistoryInteractorModels.wallet(2, hasAccount: false)
        fixture.events.notify(with: SelectedAccountChanged(account: unavailableAccount))
        XCTAssertTrue(fixture.service.calls.isEmpty)
        XCTAssertEqual(fixture.output.failures, [false])
        XCTAssertNotEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "filtering")
    }
}

@MainActor
final class HistoryInteractorRequestOwnershipTests: XCTestCase {
    func testRepeatedReloadRejectsThePreviousResponseWithTheSamePagination() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        XCTAssertTrue(fixture.events.dispatchQueue === DispatchQueue.main)
        fixture.sut.reload()
        fixture.sut.reload()
        let deliveries = fixture.output.deliveries.count
        await(try fixture.call()).complete(.success(HistoryInteractorModels.page(["obsolete"])))
        XCTAssertEqual(fixture.output.deliveries.count, deliveries)
        let current = HistoryInteractorModels.page(["current"])
        await(try fixture.call(1)).complete(.success(current))
        XCTAssertEqual(fixture.sut.pages, [current])
    }

    func testFailedAccountDependencyReplacementClearsRowsAndRejectsAnOldResponse() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.sut.reload()
        fixture.dependencies.failure = HistoryInteractorFailure.dependency
        fixture.events.notify(with: SelectedAccountChanged(account: HistoryInteractorModels.wallet(2)))
        XCTAssertEqual(fixture.output.unsupportedCount, 1)
        XCTAssertEqual(fixture.service.calls.count, 1)
        XCTAssertEqual(fixture.dependencies.creations.count, 2)
        XCTAssertTrue(fixture.sut.pages.isEmpty)
        XCTAssertEqual(fixture.output.resets, 1)
        XCTAssertTrue(fixture.output.deliveries.isEmpty)
        let deliveries = fixture.output.deliveries.count
        await(try fixture.call()).complete(.success(HistoryInteractorModels.page(["old-wallet"])))
        XCTAssertEqual(fixture.output.deliveries.count, deliveries)
        XCTAssertTrue(fixture.sut.pages.isEmpty)
    }

    func testFailedChainDependencyReplacementClearsRowsAndRejectsAnOldResponse() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.sut.reload()
        fixture.dependencies.failure = HistoryInteractorFailure.dependency
        fixture.sut.chainAssetChanged(try HistoryInteractorModels.chainAsset("unsupported-chain", assetId: "9"))
        XCTAssertEqual(fixture.output.unsupportedCount, 1)
        XCTAssertEqual(fixture.service.calls.count, 1)
        XCTAssertTrue(fixture.sut.pages.isEmpty)
        XCTAssertEqual(fixture.output.resets, 1)
        XCTAssertTrue(fixture.output.deliveries.isEmpty)
        let deliveries = fixture.output.deliveries.count
        await(try fixture.call()).complete(.success(HistoryInteractorModels.page(["old-chain"])))
        XCTAssertEqual(fixture.output.deliveries.count, deliveries)
        XCTAssertTrue(fixture.sut.pages.isEmpty)
        fixture.sut.reload()
        XCTAssertEqual(fixture.service.calls.count, 1, "Failed rebinding must not reuse the previous chain's service")
        XCTAssertEqual(fixture.output.unsupportedCount, 2)
    }

    func testMissingHistoryServiceIsRecreatedAndKeepsCurrentCachedRowsDuringReload() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        let pages = fixture.sut.pages
        fixture.dependencies.dependencies = nil
        fixture.sut.reload()
        XCTAssertEqual(fixture.dependencies.creations.count, 2)
        XCTAssertEqual(fixture.sut.pages, pages)
        XCTAssertTrue(fixture.output.failures.isEmpty)
        let restored = HistoryInteractorModels.page(["restored"])
        await(try fixture.call()).complete(.success(restored))
        XCTAssertEqual(fixture.sut.pages, [restored])
    }
}

@MainActor
final class HistoryInteractorEventQueueTests: XCTestCase {
    func testRealBackgroundAccountEventClearsRowsAndRebindsOnTheMainQueue() async throws {
        let events = EventCenter()
        let fixture = try HistoryInteractorFixture(in: self, eventCenter: events)
        try await fixture.loadCache(in: self)
        let replacement = HistoryInteractorModels.wallet(2)
        let cleared = expectation(description: "Account event cleared old rows on the UI queue")
        fixture.output.onReset = {
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(fixture.sut.selectedAccount.metaId, replacement.metaId)
            XCTAssertTrue(fixture.output.deliveries.isEmpty)
            XCTAssertTrue(fixture.sut.pages.isEmpty)
            cleared.fulfill()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            XCTAssertFalse(Thread.isMainThread)
            events.notify(with: SelectedAccountChanged(account: replacement))
        }
        await fulfillment(of: [cleared], timeout: 3)
        fixture.output.onReset = nil
        XCTAssertEqual(fixture.dependencies.creations.count, 2)
        XCTAssertEqual(fixture.dependencies.creations.last?.1.metaId, replacement.metaId)
        let accountRequest = fixture.sut.chainAsset.chain.accountRequest()
        XCTAssertEqual(try fixture.call().address, replacement.fetch(for: accountRequest)?.toAddress())
    }
}
