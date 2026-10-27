import XCTest
@testable import fearless

final class SubqueryHistoryPaginationTests: XCTestCase {
    func testRequestUsesConfiguredEndpointOwnerAndPageSize() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); let wrapper = fixture.wrapper()
        XCTAssertEqual(
            try fixture.remote(wrapper).requestFactory.createRequest().url?.absoluteString,
            "https://history.invalid/graphql"
        )
        let query = try fixture.query(wrapper)
        XCTAssertTrue(query.contains("first: 25")); XCTAssertTrue(query.contains(fixture.owner))
        XCTAssertTrue(query.contains("after: null"))
    }

    func testCursorIsEncodedAsOneGraphQLStringLiteral() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); let cursor = "page\"\n\\escape"
        let query = try fixture.query(fixture.wrapper(context: ["endCursor": cursor]))
        XCTAssertTrue(query.contains(#"after: "page\"\n\\escape""#))
    }

    func testOversizedCursorFailsWithoutDeletingLocalHistory() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        XCTAssertThrowsError(
            try fixture
                .execute(fixture.wrapper(context: ["endCursor": String(repeating: "a", count: 4097)]))
        )
        XCTAssertTrue(fixture.repository.deleted.isEmpty)
    }

    func testEmptyRemotePageTerminatesPagination() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let page = try fixture.resolve(fixture.wrapper())
        XCTAssertTrue(page.transactions.isEmpty); XCTAssertNil(page.context)
        XCTAssertEqual(fixture.repository.fetches, 1)
    }

    func testContinuationCursorIsReturnedForNextPage() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let page = try fixture.resolve(
            fixture.wrapper(),
            pageInfo: ["startCursor": "first", "endCursor": "next", "hasNextPage": true]
        )
        XCTAssertEqual(page.context, ["startCursor": "first", "endCursor": "next"])
    }

    func testTerminalPageDoesNotOfferAnotherCursor() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let page = try fixture.resolve(
            fixture.wrapper(),
            pageInfo: ["startCursor": "first", "endCursor": "last", "hasNextPage": false]
        )
        XCTAssertNil(page.context)
    }

    func testQueryRequestsExplicitPaginationCompletionFlag() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        XCTAssertTrue(try fixture.query(fixture.wrapper()).contains("hasNextPage"))
    }

    func testStartCursorWithoutEndCursorCannotAdvancePagination() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let page = try fixture.resolve(
            fixture.wrapper(),
            pageInfo: ["startCursor": "first", "hasNextPage": true]
        )
        XCTAssertNil(page.context, "A continuation needs the end cursor; otherwise it repeats the first page")
    }
}
