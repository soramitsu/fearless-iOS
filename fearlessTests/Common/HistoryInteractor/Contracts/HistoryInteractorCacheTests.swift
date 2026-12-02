import XCTest
@testable import fearless

@MainActor
final class HistoryInteractorCacheTests: XCTestCase {
    func testSetupPublishesRealCachedRowsThenStartsOneRefreshAndRegistersEvents() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        XCTAssertFalse(fixture.sut.loadNext())
        await fixture.start(in: self)
        XCTAssertEqual(fixture.output.deliveries.map { $0.page }, [HistoryInteractorModels.page(["cached"], next: "2")])
        XCTAssertEqual(fixture.output.deliveries.map { $0.reload }, [true])
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "loading")
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.page, Pagination(count: 3))
        XCTAssertNil(fixture.sut.dataLoadingState.contractSnapshot.other)
        XCTAssertFalse(fixture.sut.loadNext())
        XCTAssertEqual(fixture.cache.source.calls.count, 1)
        XCTAssertTrue(fixture.service.calls.isEmpty)
        XCTAssertEqual(fixture.events.additions, 1)
        XCTAssertTrue(fixture.events.observer === fixture.sut)
        XCTAssertEqual(fixture.output.filterDeliveries.count, 1)
        XCTAssertEqual(fixture.dependencies.creations.first?.1.metaId, fixture.sut.selectedAccount.metaId)
    }

    func testFreshProviderDataReplacesCachedRowsAndPersistsTheRealEncodedPage() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        let fresh = HistoryInteractorModels.page(["fresh-a", "fresh-b"], next: "next")
        try await fixture.loadCache(fresh, in: self)
        XCTAssertEqual(fixture.sut.pages, [fresh])
        XCTAssertEqual(fixture.output.deliveries.last?.page, fresh)
        XCTAssertEqual(fixture.output.deliveries.last?.reload, true)
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "loaded")
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.page, Pagination(count: 2))
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.next, fresh.context)
        let payload = try XCTUnwrap(fixture.cache.repository.current?.payload)
        XCTAssertEqual(try JSONDecoder().decode(AssetTransactionPageData.self, from: payload), fresh)
    }

    func testEmptyRepositoryPublishesEmptyHistoryBeforeRemoteInsert() async throws {
        let fixture = try HistoryInteractorFixture(in: self, cached: nil)
        await fixture.start(in: self)
        XCTAssertEqual(fixture.output.deliveries.first?.page, HistoryInteractorModels.page([]))
        let inserted = HistoryInteractorModels.page(["inserted"])
        try await fixture.cache.complete(.success(inserted), in: self)
        XCTAssertEqual(fixture.sut.pages, [inserted])
        XCTAssertEqual(fixture.output.deliveries.map { $0.reload }, [true, true])
        XCTAssertFalse(fixture.sut.loadNext())
    }

    func testUnchangedRemotePageEndsLoadingAndKeepsTheCachedNextCursor() async throws {
        let cached = HistoryInteractorModels.page(["same"], next: "retry")
        let fixture = try HistoryInteractorFixture(in: self, cached: cached)
        try await fixture.loadCache(cached, in: self)
        XCTAssertEqual(fixture.output.deliveries.map { $0.page }, [cached, cached])
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "loaded")
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.next, cached.context)
        XCTAssertTrue(fixture.sut.loadNext())
        XCTAssertEqual(try fixture.call().pagination.context, cached.context)
    }

    func testCacheRefreshFailurePreservesRowsAndAllowsExplicitRetry() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        await fixture.start(in: self)
        try await fixture.cache.complete(.failure(HistoryInteractorFailure.cacheRefresh), in: self)
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "loaded")
        XCTAssertEqual(fixture.sut.pages.first?.transactions.first?.transactionId, "cached")
        XCTAssertEqual(fixture.output.deliveries.last?.page.transactions.first?.transactionId, "cached")
        XCTAssertFalse(fixture.logger.debugMessages.isEmpty)
        XCTAssertFalse(fixture.sut.loadNext())
        XCTAssertEqual(fixture.output.failures, [true])
        fixture.sut.reload()
        let recovered = HistoryInteractorModels.page(["recovered"])
        await(try fixture.call()).complete(.success(recovered))
        XCTAssertEqual(fixture.sut.pages, [recovered])
    }

    func testProviderDeletionClearsRowsAndEndsLoadingInsteadOfRetainingDeletedCache() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        await fixture.start(in: self)
        try await fixture.cache.complete(.success(nil), in: self)
        XCTAssertNil(fixture.cache.repository.current)
        XCTAssertTrue(fixture.sut.pages.flatMap { $0.transactions }.isEmpty)
        XCTAssertEqual(fixture.output.deliveries.last?.page.transactions.count, 0)
        XCTAssertNotEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "loading")
    }

    func testInitialRepositoryFailureReachesTheConsumerAsAnEmptyHistoryFailure() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        fixture.cache.repository.initialReadFailure = HistoryInteractorFailure.cacheRead
        let handled = expectation(description: "SUT handled the real failed cache registration")
        var acknowledged = false
        let acknowledge = {
            if !acknowledged { acknowledged = true; handled.fulfill() }
        }
        fixture.logger.onError = acknowledge
        fixture.output.onFailure = acknowledge
        fixture.sut.setup(with: fixture.output)
        await fulfillment(of: [handled], timeout: 3)
        XCTAssertEqual(fixture.output.failures, [false])
        XCTAssertTrue(fixture.sut.pages.isEmpty)
        XCTAssertTrue(fixture.service.calls.isEmpty)
    }

    func testDependencyCreationFailureReportsUnsupportedAndStillPublishesFilters() throws {
        let fixture = try HistoryInteractorFixture(in: self)
        fixture.dependencies.failure = HistoryInteractorFailure.dependency
        fixture.sut.setup(with: fixture.output)
        XCTAssertEqual(fixture.output.unsupportedCount, 1)
        XCTAssertEqual(fixture.output.filterDeliveries.count, 1)
        XCTAssertTrue(fixture.service.calls.isEmpty)
        XCTAssertFalse(fixture.sut.loadNext())
    }
}
