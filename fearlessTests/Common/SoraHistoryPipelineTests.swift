import XCTest
@testable import fearless

final class SoraHistoryPipelineTests: XCTestCase {
    func testMatchingAssetTransferMapsDecimalAmountAndFee() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let page = try fixture.resolveSora(fixture.wrapper(), nodes: [fixture.soraNode()])
        let transaction = try XCTUnwrap(page.transactions.first)
        XCTAssertEqual(transaction.amount.decimalValue, Decimal(string: "123.45"))
        XCTAssertEqual(transaction.fees.first?.amount.decimalValue, Decimal(string: "0.25"))
        XCTAssertEqual(transaction.type, TransactionType.outgoing.rawValue)
        XCTAssertEqual(transaction.peerName, fixture.peer)
    }

    func testUnrelatedAssetIsExcluded() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        XCTAssertTrue(
            try fixture.resolveSora(fixture.wrapper(), nodes: [fixture.soraNode(assetId: "other")])
                .transactions.isEmpty
        )
    }

    func testLocalPendingDoesNotExposeUnrelatedRemoteAsset() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        fixture.repository.items = [fixture.local(id: "pending")]
        let page = try fixture.resolveSora(fixture.wrapper(), nodes: [fixture.soraNode(assetId: "other")])
        XCTAssertEqual(page.transactions.map(\.transactionId), ["pending"])
    }

    func testFailedTransferRetainsRejectedStatus() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let page = try fixture.resolveSora(fixture.wrapper(), nodes: [fixture.soraNode(success: false)])
        XCTAssertEqual(page.transactions.first?.status, .rejected)
    }

    func testFailedSwapRetainsRejectedStatus() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let node = fixture.soraNode(module: "liquidityProxy", method: "swap", success: false)
        let page = try fixture.resolveSora(fixture.wrapper(), nodes: [node])
        XCTAssertEqual(page.transactions.first?.status, .rejected)
    }

    func testFailedBridgeRetainsRejectedStatus() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let node = fixture.soraNode(module: "ethBridge", method: "transferToSidechain", success: false)
        let page = try fixture.resolveSora(fixture.wrapper(), nodes: [node])
        XCTAssertEqual(page.transactions.first?.status, .rejected)
    }

    func testFailedExtrinsicRetainsRejectedStatus() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let node = fixture.soraNode(module: "staking", method: "bond", success: false)
        let page = try fixture.resolveSora(fixture.wrapper(), nodes: [node])
        XCTAssertEqual(page.transactions.first?.status, .rejected)
    }

    func testEmptyPageHasNoContinuation() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let page = try fixture.resolveSora(fixture.wrapper())
        XCTAssertTrue(page.transactions.isEmpty); XCTAssertNil(page.context)
    }

    func testTerminalPageDoesNotOfferCursor() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let page = try fixture.resolveSora(
            fixture.wrapper(),
            pageInfo: ["startCursor": "first", "endCursor": "last", "hasNextPage": false]
        )
        XCTAssertNil(page.context)
    }

    func testNonterminalPageRetainsContinuation() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let page = try fixture.resolveSora(
            fixture.wrapper(),
            pageInfo: ["endCursor": "next", "hasNextPage": true]
        )
        XCTAssertEqual(page.context?["endCursor"], "next")
    }

    func testLaterPagesDoNotRefetchLocalPendingItems() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        fixture.repository.items = [fixture.local(id: "pending")]
        let page = try fixture.resolveSora(
            fixture.wrapper(context: ["endCursor": "previous"]),
            nodes: [fixture.soraNode()]
        )
        XCTAssertEqual(
            page.transactions.map(\.transactionId),
            ["tx"]
        ); XCTAssertEqual(fixture.repository.fetches, 0)
    }

    func testSwapOnlyFilterStillQueriesSupportedHistory() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let wrapper = fixture.wrapper(filters: [.init(type: .swap, selected: true)])
        XCTAssertFalse(wrapper.dependencies.isEmpty, "A supported swap filter must issue its history request")
    }

    func testMissingEndpointPreservesLocalPendingItems() throws {
        let fixture = try SubqueryHistoryPipelineFixture(hasEndpoint: false, kind: .sora)
        fixture.repository.items = [fixture.local(id: "pending")]
        let page = try fixture.execute(fixture.wrapper())
        XCTAssertEqual(page.transactions.map(\.transactionId), ["pending"]); XCTAssertNil(page.context)
    }

    func testRemoteFailurePreservesPendingCache() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        fixture.repository.items = [fixture.local(id: "pending")]
        let wrapper = fixture.wrapper(); let failure = NSError(domain: "history failure", code: 1)
        try fixture.typedRemote(wrapper, SoraSubsquidHistoryConnectionResponse.self)
            .result = .failure(failure)
        XCTAssertThrowsError(try fixture.execute(wrapper)) { XCTAssertEqual($0 as NSError, failure) }
        XCTAssertTrue(fixture.repository.deleted.isEmpty)
    }

    func testStartCursorWithoutEndCursorCannotAdvancePagination() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let page = try fixture.resolveSora(
            fixture.wrapper(),
            pageInfo: ["startCursor": "first", "hasNextPage": true]
        )
        XCTAssertNil(page.context, "A continuation needs the end cursor; otherwise it repeats the first page")
    }
}
