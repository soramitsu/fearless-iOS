import XCTest
@testable import fearless

@MainActor
final class HistoryInteractorPaginationTests: XCTestCase {
    func testLoadNextUsesWalletAddressAssetFiltersAndCursorWithoutDuplicatingInFlightCall() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        XCTAssertTrue(fixture.sut.loadNext())
        XCTAssertTrue(fixture.sut.loadNext())
        XCTAssertEqual(fixture.service.calls.count, 1)
        let call = try fixture.call()
        let accountRequest = fixture.sut.chainAsset.chain.accountRequest()
        let expectedAddress = try XCTUnwrap(fixture.sut.selectedAccount.fetch(for: accountRequest)?.toAddress())
        XCTAssertEqual(call.address, expectedAddress)
        XCTAssertEqual(call.chain, fixture.sut.chainAsset.chain)
        XCTAssertEqual(call.asset, fixture.sut.chainAsset.asset)
        XCTAssertEqual(call.pagination, Pagination(count: 3, context: ["cursor": "2"]))
        XCTAssertEqual(call.filters.map { $0.type }, [.transfer])
        XCTAssertEqual(call.filters.map { $0.selected }, [true])
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.other, Pagination(count: 1))
    }

    func testNextPageAppendsRowsAndCarriesItsCursorToTheFollowingRequest() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        XCTAssertTrue(fixture.sut.loadNext())
        let second = HistoryInteractorModels.page(["second-a", "second-b"], next: "3")
        await(try fixture.call()).complete(.success(second))
        XCTAssertEqual(fixture.sut.pages, [HistoryInteractorModels.page(["fresh"], next: "2"), second])
        XCTAssertEqual(fixture.output.deliveries.last?.reload, false)
        let expectedPage = Pagination(count: 2, context: ["cursor": "2"])
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.page, expectedPage)
        XCTAssertTrue(fixture.sut.loadNext())
        XCTAssertEqual(try fixture.call(1).pagination, Pagination(count: 3, context: ["cursor": "3"]))
    }

    func testMissingPageKeepsCachedRowsAndRequiresExplicitRecovery() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        XCTAssertTrue(fixture.sut.loadNext())
        await(try fixture.call()).complete(.success(nil))
        XCTAssertEqual(fixture.output.failures, [true])
        XCTAssertEqual(fixture.sut.pages, [HistoryInteractorModels.page(["fresh"], next: "2")])
        XCTAssertEqual(fixture.output.deliveries.last?.page, fixture.sut.pages.first)
        XCTAssertFalse(fixture.sut.loadNext())
        XCTAssertEqual(fixture.service.calls.count, 1)
    }

    func testFailedNextPageKeepsExistingRowsUntilExplicitReload() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        XCTAssertTrue(fixture.sut.loadNext())
        await(try fixture.call()).complete(.failure(HistoryInteractorFailure.page))
        XCTAssertEqual(fixture.output.failures, [true])
        XCTAssertEqual(fixture.sut.pages, [HistoryInteractorModels.page(["fresh"], next: "2")])
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.page, Pagination(count: 1))
        XCTAssertFalse(fixture.sut.loadNext())
        XCTAssertEqual(fixture.service.calls.count, 1)
        fixture.sut.reload()
        XCTAssertEqual(try fixture.call(1).pagination, Pagination(count: 3))
        await(try fixture.call(1)).complete(.success(HistoryInteractorModels.page(["retry-success"])))
        XCTAssertEqual(fixture.output.deliveries.last?.page.transactions.first?.transactionId, "retry-success")
    }

    func testFailureFlagIsFalseWhenEveryCachedPageIsEmpty() async throws {
        let empty = HistoryInteractorModels.page([], next: "next")
        let fixture = try HistoryInteractorFixture(in: self, cached: empty)
        try await fixture.loadCache(empty, in: self)
        XCTAssertTrue(fixture.sut.loadNext())
        await(try fixture.call()).complete(.failure(HistoryInteractorFailure.page))
        XCTAssertEqual(fixture.output.failures, [false])
        XCTAssertFalse(fixture.sut.loadNext())
    }

    func testReloadIgnoresAnOlderNextPageWithADifferentCursor() async throws {
        let fixture = try HistoryInteractorFixture(in: self)
        try await fixture.loadCache(in: self)
        XCTAssertTrue(fixture.sut.loadNext())
        fixture.sut.reload()
        let count = fixture.output.deliveries.count
        await(try fixture.call()).complete(.success(HistoryInteractorModels.page(["obsolete-page"])))
        XCTAssertEqual(fixture.output.deliveries.count, count)
        XCTAssertEqual(fixture.sut.dataLoadingState.contractSnapshot.kind, "filtering")
        await(try fixture.call(1)).complete(.success(HistoryInteractorModels.page(["reloaded"])))
        XCTAssertEqual(fixture.sut.pages, [HistoryInteractorModels.page(["reloaded"])])
        XCTAssertEqual(fixture.output.deliveries.last?.reload, true)
    }
}
