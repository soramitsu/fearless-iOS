import XCTest
@testable import fearless

final class SquidHistoryMappingContractTests: XCTestCase {
    func testOutgoingWireTransferPreservesExactAmountPeerAndTimestamp() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind)
            let transaction = try XCTUnwrap(fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()])
                .transactions.first)
            XCTAssertEqual(transaction.transactionId, "tx")
            XCTAssertEqual(transaction.amount.decimalValue, Decimal(string: "123.45"))
            XCTAssertEqual(transaction.type, TransactionType.outgoing.rawValue)
            XCTAssertEqual(transaction.peerName, fixture.peer); XCTAssertEqual(
                transaction.timestamp,
                1_700_000_000
            )
            XCTAssertEqual(transaction.status, .commited)
        }
    }

    func testTransactionRetainsReviewedAssetIdentity() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind)
            let transaction = try XCTUnwrap(fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()])
                .transactions.first)
            XCTAssertEqual(transaction.assetId, fixture.asset.id, kind.rawValue)
        }
    }

    func testIncomingWireTransferUsesSenderAsPeer() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind)
            let transaction = try XCTUnwrap(fixture.resolve(
                fixture.wrapper(),
                nodes: [fixture.transfer(incoming: true)]
            ).transactions.first)
            XCTAssertEqual(transaction.type, TransactionType.incoming.rawValue)
            XCTAssertEqual(transaction.peerName, fixture.peer)
        }
    }

    func testRejectedWireTransferKeepsAmountAndFailureState() throws {
        for kind in SquidHistoryFixture.Kind.allCases {
            let fixture = try SquidHistoryFixture(kind)
            let transaction = try XCTUnwrap(fixture.resolve(
                fixture.wrapper(),
                nodes: [fixture.transfer(success: false)]
            ).transactions.first)
            XCTAssertEqual(transaction.status, .rejected)
            XCTAssertEqual(transaction.amount.decimalValue, Decimal(string: "123.45"))
        }
    }

    func testOffsetTransferFeeUsesAssetPrecision() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let transaction = try XCTUnwrap(fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()])
                .transactions.first)
            XCTAssertEqual(transaction.fees.count, 1)
            XCTAssertEqual(transaction.fees.first?.amount.decimalValue, Decimal(string: "0.25"))
        }
    }

    func testOffsetRewardPreservesAmountEraAndValidator() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let transaction = try XCTUnwrap(fixture.resolve(fixture.wrapper(), nodes: [fixture.reward()])
                .transactions.first)
            XCTAssertEqual(transaction.amount.decimalValue, Decimal(string: "2.5"))
            XCTAssertEqual(transaction.type, TransactionType.reward.rawValue)
            XCTAssertEqual(transaction.details, "#19"); XCTAssertEqual(
                transaction.peerFirstName,
                fixture.peer
            )
            XCTAssertTrue(transaction.fees.isEmpty)
        }
    }

    func testSubsquidSlashPreservesSlashType() throws {
        let fixture = try SquidHistoryFixture(.subsquid)
        let transaction = try XCTUnwrap(fixture.resolve(
            fixture.wrapper(),
            nodes: [fixture.reward(isReward: false)]
        ).transactions.first)
        XCTAssertEqual(transaction.type, TransactionType.slash.rawValue)
        XCTAssertEqual(transaction.amount.decimalValue, Decimal(string: "2.5"))
    }

    func testSubsquidFailedExtrinsicPreservesCallAndFee() throws {
        let fixture = try SquidHistoryFixture(.subsquid)
        let node: [String: Any] = [
            "id": "event", "timestamp": "1700000000000", "address": fixture.owner,
            "extrinsic": [
                "hash": "extrinsic-hash",
                "module": "staking",
                "call": "bond",
                "fee": "25",
                "success": false
            ]
        ]
        let transaction = try XCTUnwrap(fixture.resolve(fixture.wrapper(), nodes: [node]).transactions.first)
        XCTAssertEqual(transaction.status, .rejected); XCTAssertEqual(
            transaction.type,
            TransactionType.extrinsic.rawValue
        )
        XCTAssertEqual(transaction.peerFirstName, "staking"); XCTAssertEqual(transaction.peerLastName, "bond")
        XCTAssertEqual(transaction.amount.decimalValue, Decimal(string: "0.25")); XCTAssertEqual(
            transaction.reason,
            "extrinsic-hash"
        )
    }

    func testOffsetHistorySortsRemoteRecordsByDescendingTimestamp() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind)
            let page = try fixture.resolve(fixture.wrapper(), nodes: [
                fixture.transfer(id: "old", timestamp: 1_700_000_000),
                fixture.transfer(id: "new", timestamp: 1_700_000_005)
            ])
            XCTAssertEqual(page.transactions.map(\.transactionId), ["new", "old"])
        }
    }

    func testTaggedTokenTransferCannotLeakIntoNativeHistory() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind); var node = fixture.transfer()
            var transfer = try XCTUnwrap(node["transfer"] as? [String: Any]); transfer["assetId"] = "7"
            node["transfer"] = transfer
            XCTAssertTrue(
                try fixture.resolve(fixture.wrapper(), nodes: [node]).transactions.isEmpty,
                kind.rawValue
            )
        }
    }

    func testTaggedTokenFilterStillAppliesWhenLocalPendingRowsExist() throws {
        for kind in SquidHistoryFixture.Kind.offsetKinds {
            let fixture = try SquidHistoryFixture(kind); var node = fixture.transfer()
            fixture.repository.items = [fixture.local(id: "pending")]
            var transfer = try XCTUnwrap(node["transfer"] as? [String: Any]); transfer["assetId"] = "7"
            node["transfer"] = transfer
            let page = try fixture.resolve(fixture.wrapper(), nodes: [node])
            XCTAssertEqual(page.transactions.map(\.transactionId), ["pending"], kind.rawValue)
        }
    }
}
