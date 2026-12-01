import XCTest
@testable import fearless

final class SquidHistoryPaginationContractTests: XCTestCase {
    func testEmptyPageTerminatesForEveryExplorer() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind)
            let page = try fixture.resolve(fixture.wrapper())
            XCTAssertTrue(page.transactions.isEmpty); XCTAssertNil(page.context, kind.rawValue)
        }
    }

    func testShortOffsetPageTerminates() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let page = try fixture.resolve(fixture.wrapper(count: 2), nodes: [fixture.transfer()])
            XCTAssertEqual(page.transactions.count, 1); XCTAssertNil(page.context, kind.rawValue)
        }
    }

    func testFullOffsetPageAdvancesByRequestedCount() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let page = try fixture.resolve(
                fixture.wrapper(count: 2, context: ["endCursor": "6"]),
                nodes: [fixture.transfer(id: "one"), fixture.transfer(id: "two")]
            )
            XCTAssertEqual(page.transactions.count, 2); XCTAssertEqual(page.context, ["endCursor": "8"])
        }
    }

    func testFullForeignAssetPageAdvancesUsingUnfilteredRemoteCount() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let nodes = try ["one", "two"].map { id -> [String: Any] in
                var node = fixture.transfer(id: id)
                var transfer = try XCTUnwrap(node["transfer"] as? [String: Any])
                transfer["assetId"] = "7"
                node["transfer"] = transfer
                return node
            }
            let page = try fixture.resolve(
                fixture.wrapper(count: 2, context: ["endCursor": "6"]),
                nodes: nodes
            )
            XCTAssertTrue(page.transactions.isEmpty, kind.rawValue)
            XCTAssertEqual(page.context, ["endCursor": "8"], kind.rawValue)
        }
    }

    func testLocalPendingRowsCannotCreateRemoteContinuation() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            fixture.repository.items = [fixture.local(id: "one"), fixture.local(id: "two")]
            let page = try fixture.resolve(fixture.wrapper(count: 2))
            XCTAssertEqual(page.transactions.count, 2); XCTAssertNil(page.context, kind.rawValue)
        }
    }

    func testLaterPageDoesNotRepeatOrDeletePendingLocalRows() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind); fixture.repository
                .items = [fixture.local(id: "pending")]
            let page = try fixture.resolve(
                fixture.wrapper(context: ["endCursor": "2"]),
                nodes: [fixture.transfer()]
            )
            XCTAssertEqual(page.transactions.map(\.transactionId), ["tx"])
            XCTAssertEqual(fixture.repository.fetches, 0); XCTAssertTrue(fixture.repository.deleted.isEmpty)
        }
    }

    func testMissingEndpointReturnsPendingRowsAndStopsPagination() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind, hasEndpoint: false)
            fixture.repository.items = [fixture.local(id: "pending")]
            let page = try fixture.execute(fixture.wrapper())
            XCTAssertEqual(page.transactions.map(\.transactionId), ["pending"])
            XCTAssertNil(page.context, kind.rawValue); XCTAssertTrue(fixture.repository.deleted.isEmpty)
        }
    }

    func testExplicitCompletedContextSkipsAllOperations() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind)
            let context = ["history.complete.transfers": "true", "history.complete.rewards": "true",
                           "history.complete.extrinsics": "true"]
            let wrapper = fixture.wrapper(context: context); let page = try fixture.execute(wrapper)
            XCTAssertNil(page.context); XCTAssertTrue(page.transactions.isEmpty)
            XCTAssertTrue(wrapper.dependencies.isEmpty); XCTAssertEqual(fixture.repository.fetches, 0)
        }
    }

    func testGiantResponseIsTerminalEvenWhenPageCountIsFilled() throws {
        let fixture = try SquidHistoryFixture(.giantsquid)
        let page = try fixture.resolve(fixture.wrapper(count: 1), nodes: [fixture.transfer()])
        XCTAssertEqual(page.transactions.count, 1); XCTAssertNil(page.context)
    }

    func testOverflowingOffsetTerminatesWithoutCrashing() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let page = try fixture.resolve(
                fixture.wrapper(count: 1, context: ["endCursor": String(Int.max)]),
                nodes: [fixture.transfer()]
            )
            XCTAssertEqual(page.transactions.count, 1)
            XCTAssertNil(page.context, kind.rawValue)
        }
    }
}
