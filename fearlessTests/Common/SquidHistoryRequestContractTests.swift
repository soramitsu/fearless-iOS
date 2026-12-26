import XCTest
@testable import fearless

final class SquidHistoryRequestContractTests: XCTestCase {
    func testRequestsUseConfiguredEndpointJSONPostAndReviewedOwner() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind); let wrapper = fixture.wrapper()
            let request = try fixture.request(wrapper)
            XCTAssertEqual(request.url?.absoluteString, "https://history.invalid/\(kind.rawValue)")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertTrue(try fixture.query(wrapper).contains(fixture.owner))
        }
    }

    func testOffsetRequestsCarryPageSizeAndContinuation() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let query = try fixture.query(fixture.wrapper(count: 7, context: ["endCursor": "14"]))
            XCTAssertTrue(query.contains("limit: 7")); XCTAssertTrue(query.contains("offset: 14"))
            XCTAssertTrue(query.contains("orderBy: timestamp_DESC"))
        }
    }

    func testMalformedOffsetCannotInjectGraphQL() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let query = try fixture.query(fixture.wrapper(context: ["endCursor": "1) { injected"]))
            XCTAssertTrue(query.contains("offset: 0")); XCTAssertFalse(query.contains("injected"))
        }
    }

    func testTransferOnlyOffsetQueriesExcludeRewardAndExtrinsicRecords() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let query = try fixture.query(fixture.wrapper(filters: [.init(type: .transfer, selected: true)]))
            XCTAssertTrue(query.contains("reward_isNull: true"))
            XCTAssertFalse(query.contains("transfer_isNull: true"))
            if kind == .subsquid {
                XCTAssertTrue(query.contains("extrinsic_isNull: true"))
            }
        }
    }

    func testRewardOnlyOffsetQueriesExcludeTransfers() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let query = try fixture.query(fixture.wrapper(filters: [.init(type: .reward, selected: true)]))
            XCTAssertTrue(query.contains("transfer_isNull: true"))
            XCTAssertFalse(query.contains("reward_isNull: true"))
        }
    }

    func testGiantQueryUsesAccountRelationAndRequestsTransferIdentity() throws {
        let fixture = try SquidHistoryFixture(.giantsquid)
        let query = try fixture.query(fixture.wrapper())
        XCTAssertTrue(query.contains("account: {id_eq: \"\(fixture.owner)\"}"))
        for field in ["extrinsicHash", "amount", "timestamp", "success", "direction"] {
            XCTAssertTrue(query.contains(field))
        }
    }

    func testNoSourcesProducesTerminalPageWithoutRepositoryOrNetworkOperations() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind); let wrapper = fixture.wrapper(filters: [])
            let page = try fixture.execute(wrapper)
            XCTAssertTrue(page.transactions.isEmpty); XCTAssertNil(page.context)
            XCTAssertTrue(wrapper.dependencies.isEmpty); XCTAssertEqual(fixture.repository.fetches, 0)
        }
    }

    func testGiantNonUtilityAssetDoesNotRequestNativeHistory() throws {
        let fixture = try SquidHistoryFixture(.giantsquid, utility: false); let wrapper = fixture.wrapper()
        let page = try fixture.execute(wrapper)
        XCTAssertTrue(page.transactions.isEmpty); XCTAssertNil(page.context)
        XCTAssertTrue(wrapper.dependencies.isEmpty); XCTAssertEqual(fixture.repository.fetches, 0)
    }
}
