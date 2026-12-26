import XCTest
@testable import fearless

@MainActor
final class HistoryInteractorFilterTests: XCTestCase {
    func testApplyingFiltersReloadsFirstPageThenAppendsFilteredPagination() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.sut.applyFilters(HistoryInteractorModels.filters(.reward))
        XCTAssertEqual(try fixture.call().filters.map { $0.type }, [.reward])
        XCTAssertEqual(fixture.output.filterDeliveries.count, 2)
        XCTAssertFalse(fixture.sut.loadNext())
        let first = HistoryInteractorModels.page(["reward-one"], next: "reward-next")
        await(try fixture.call()).complete(.success(first))
        XCTAssertEqual(fixture.sut.pages, [first])
        XCTAssertEqual(fixture.output.deliveries.last?.reload, true)
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "filtered")
        XCTAssertTrue(fixture.sut.loadNext())
        XCTAssertTrue(fixture.sut.loadNext())
        XCTAssertEqual(fixture.service.calls.count, 2)
        XCTAssertEqual(try fixture.call(1).pagination.context, first.context)
        let second = HistoryInteractorModels.page(["reward-two"])
        await(try fixture.call(1)).complete(.success(second))
        XCTAssertEqual(fixture.sut.pages, [first, second])
        XCTAssertEqual(fixture.output.deliveries.last?.reload, false)
        XCTAssertFalse(fixture.sut.loadNext())
    }

    func testFilteredNextPageFailurePreservesRowsUntilExplicitReload() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.sut.applyFilters(HistoryInteractorModels.filters(.other))
        let first = HistoryInteractorModels.page(["extrinsic"], next: "retry")
        await(try fixture.call()).complete(.success(first))
        XCTAssertTrue(fixture.sut.loadNext())
        await(try fixture.call(1)).complete(.failure(HistoryInteractorFailure.page))
        XCTAssertEqual(fixture.output.failures, [true])
        XCTAssertEqual(fixture.sut.pages, [first])
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "filtered")
        XCTAssertFalse(fixture.sut.loadNext())
        XCTAssertEqual(fixture.service.calls.count, 2)
        fixture.sut.reload()
        XCTAssertNil(try fixture.call(2).pagination.context)
        let recovered = HistoryInteractorModels.page(["recovered"])
        await(try fixture.call(2)).complete(.success(recovered))
        XCTAssertEqual(fixture.sut.pages, [recovered])
    }

    func testUnfilteredProviderRefreshCannotOverwriteActiveFilteredRows() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.sut.applyFilters(HistoryInteractorModels.filters(.swap))
        let filtered = HistoryInteractorModels.page(["swap"])
        await(try fixture.call()).complete(.success(filtered))
        let deliveries = fixture.output.deliveries.count
        try await fixture.cache.refresh(.success(HistoryInteractorModels.page(["unfiltered"])), in: self)
        XCTAssertEqual(fixture.output.deliveries.count, deliveries)
        XCTAssertEqual(fixture.sut.pages, [filtered])
        let payload = try XCTUnwrap(fixture.cache.repository.current?.payload)
        let persisted = try JSONDecoder().decode(AssetTransactionPageData.self, from: payload)
        XCTAssertEqual(persisted.transactions.first?.transactionId, "unfiltered")
    }

    func testOlderFilterResponseCannotReplaceTheNewFilterWithTheSamePagination() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.sut.applyFilters(HistoryInteractorModels.filters(.reward))
        fixture.sut.applyFilters(HistoryInteractorModels.filters(.swap))
        let deliveries = fixture.output.deliveries.count
        await(try fixture.call()).complete(.success(HistoryInteractorModels.page(["obsolete-reward"])))
        XCTAssertEqual(fixture.output.deliveries.count, deliveries)
        let current = HistoryInteractorModels.page(["current-swap"])
        await(try fixture.call(1)).complete(.success(current))
        XCTAssertEqual(fixture.sut.pages, [current])
        XCTAssertEqual(fixture.output.deliveries.last?.page, current)
    }

    func testOlderFilterFailureCannotEndTheNewFiltersLoadingState() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        fixture.sut.applyFilters(HistoryInteractorModels.filters(.reward))
        fixture.sut.applyFilters(HistoryInteractorModels.filters(.swap))
        await(try fixture.call()).complete(.failure(HistoryInteractorFailure.page))
        XCTAssertTrue(fixture.output.failures.isEmpty)
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "filtering")
        let current = HistoryInteractorModels.page(["swap"])
        await(try fixture.call(1)).complete(.success(current))
        XCTAssertEqual(fixture.sut.pages, [current])
    }
}
