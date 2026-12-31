import XCTest
@testable import fearless

final class SquidHistoryMergeFailureContractTests: XCTestCase {
    func testFirstPagePreservesUnmatchedPendingAheadOfRemoteHistory() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind)
            fixture.repository.items = [fixture.local(id: "pending", timestamp: 1)]
            let page = try fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()])
            XCTAssertEqual(page.transactions.map(\.transactionId), ["pending", "tx"])
            XCTAssertEqual(fixture.repository.fetches, 1); XCTAssertTrue(fixture.repository.deleted.isEmpty)
        }
    }

    func testRemoteMatchReplacesAndDeletesPendingOnce() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind); fixture.repository.items = [fixture.local(id: "tx")]
            let page = try fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()])
            XCTAssertEqual(page.transactions.map(\.transactionId), ["tx"])
            XCTAssertEqual(page.transactions.first?.status, .commited)
            XCTAssertEqual(fixture.repository.deleted, ["tx"])
        }
    }

    func testForeignAssetHashMatchCannotDeleteNativePendingTransaction() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            fixture.repository.items = [fixture.local(id: "tx")]
            var node = fixture.transfer(id: "tx")
            var transfer = try XCTUnwrap(node["transfer"] as? [String: Any])
            transfer["assetId"] = "7"
            node["transfer"] = transfer
            let page = try fixture.resolve(fixture.wrapper(), nodes: [node])
            XCTAssertEqual(page.transactions.map(\.transactionId), ["tx"], kind.rawValue)
            XCTAssertEqual(page.transactions.first?.status, .pending, kind.rawValue)
            XCTAssertEqual(page.transactions.first?.assetId, fixture.asset.id, kind.rawValue)
            XCTAssertTrue(fixture.repository.deleted.isEmpty, kind.rawValue)
        }
    }

    func testTransportFailurePreservesOriginalErrorAndLocalCache() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind); let wrapper = fixture.wrapper()
            fixture.repository.items = [fixture.local(id: "pending")]
            let failure = NSError(domain: "SquidHistoryTransport", code: 17)
            try fixture.fail(wrapper, error: failure)
            XCTAssertThrowsError(try fixture.execute(wrapper)) { XCTAssertEqual($0 as NSError, failure) }
            XCTAssertTrue(fixture.repository.deleted.isEmpty)
        }
    }

    func testGraphQLErrorCannotBecomeSuccessfulEmptyHistory() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind); fixture.repository
                .items = [fixture.local(id: "pending")]
            XCTAssertThrowsError(try fixture.resolveRaw(
                fixture.wrapper(),
                envelope: ["errors": [["message": "Unavailable indexer"]]]
            )) {
                XCTAssertEqual(($0 as? GraphQLError)?.message, "Unavailable indexer")
            }
            XCTAssertTrue(fixture.repository.deleted.isEmpty)
        }
    }

    func testMalformedTransferDoesNotDeleteLocalCache() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind); fixture.repository
                .items = [fixture.local(id: "pending")]
            let malformed: [String: Any] = kind == .giantsquid ? ["id": "bad", "transfer": ["amount": "1"]] :
                ["id": "bad"]
            XCTAssertThrowsError(try fixture.resolve(fixture.wrapper(), nodes: [malformed]))
            XCTAssertTrue(fixture.repository.deleted.isEmpty)
        }
    }

    func testLocalReadFailureCannotSilentlyDiscardPendingHistory() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind); let failure = NSError(
                domain: "SquidHistoryLocal",
                code: 9
            )
            fixture.repository.failure = failure
            XCTAssertThrowsError(try fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()])) {
                XCTAssertEqual($0 as NSError, failure)
            }
            XCTAssertTrue(fixture.repository.deleted.isEmpty)
        }
    }
}
