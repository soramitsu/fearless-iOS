import XCTest
@testable import fearless

final class ReefHistoryPipelineTests: XCTestCase {
    func testEmptyRemoteHistoryTerminates() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        let page = try fixture.resolveReef(fixture.wrapper())
        XCTAssertTrue(page.transactions.isEmpty); XCTAssertNil(page.context)
    }

    func testPendingLocalItemIsPreserved() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        fixture.repository.items = [fixture.local(id: "pending")]
        let page = try fixture.resolveReef(fixture.wrapper())
        XCTAssertEqual(page.transactions.map(\.transactionId), ["pending"])
    }

    func testTransfersContinuationIsNotDropped() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        let page = try fixture.resolveReef(
            fixture.wrapper(),
            connections: ["transfersConnection": ["edges": [],
                                                  "pageInfo": ["endCursor": "next", "hasNextPage": true]]]
        )
        XCTAssertEqual(page.context?["transfersCursor"], "next")
    }

    func testTransfersTerminalPageEndsPagination() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        let page = try fixture.resolveReef(
            fixture.wrapper(),
            connections: ["transfersConnection": ["edges": [],
                                                  "pageInfo": ["endCursor": "last", "hasNextPage": false]]]
        )
        XCTAssertNil(page.context)
    }

    func testRewardsContinuationIsNotDropped() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        let page = try fixture.resolveReef(
            fixture.wrapper(),
            connections: ["stakingsConnection": ["edges": [],
                                                 "pageInfo": ["endCursor": "next", "hasNextPage": true]]]
        )
        XCTAssertEqual(page.context?["stakingsCursor"], "next")
    }

    func testRewardsTerminalPageEndsPagination() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        let page = try fixture.resolveReef(
            fixture.wrapper(),
            connections: ["stakingsConnection": ["edges": [],
                                                 "pageInfo": ["endCursor": "last", "hasNextPage": false]]]
        )
        XCTAssertNil(page.context)
    }

    func testExtrinsicsContinuationIsNotDropped() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        let page = try fixture.resolveReef(
            fixture.wrapper(),
            connections: ["extrinsicsConnection": ["edges": [],
                                                   "pageInfo": ["endCursor": "next", "hasNextPage": true]]]
        )
        XCTAssertEqual(page.context?["extrinsicCursor"], "next")
    }

    func testExtrinsicsTerminalPageEndsPagination() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        let page = try fixture.resolveReef(
            fixture.wrapper(),
            connections: ["extrinsicsConnection": ["edges": [],
                                                   "pageInfo": ["endCursor": "last", "hasNextPage": false]]]
        )
        XCTAssertNil(page.context)
    }

    func testLaterPageDoesNotRefetchLocalPendingItems() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        fixture.repository.items = [fixture.local(id: "pending")]
        let page = try fixture.resolveReef(fixture.wrapper(context: ["transfersCursor": "old"]))
        XCTAssertTrue(page.transactions.isEmpty); XCTAssertEqual(fixture.repository.fetches, 0)
    }

    func testFailureDoesNotDeleteLocalCache() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        fixture.repository.items = [fixture.local(id: "pending")]
        let wrapper = fixture.wrapper(); let failure = NSError(domain: "history failure", code: 1)
        try fixture.typedRemote(wrapper, ReefResponseData.self).result = .failure(failure)
        XCTAssertThrowsError(try fixture.execute(wrapper)) { XCTAssertEqual($0 as NSError, failure) }
        XCTAssertTrue(fixture.repository.deleted.isEmpty)
    }

    func testMissingEndpointStillReturnsPendingLocalHistory() throws {
        let fixture = try SubqueryHistoryPipelineFixture(hasEndpoint: false, kind: .reef)
        fixture.repository.items = [fixture.local(id: "pending")]
        XCTAssertEqual(try fixture.execute(fixture.wrapper()).transactions.map(\.transactionId), ["pending"])
    }
}
