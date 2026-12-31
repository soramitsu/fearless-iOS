import XCTest
@testable import fearless

final class SubqueryHistoryPipelineTests: XCTestCase {
    func testInitialPageIncludesLocalPendingTransaction() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); fixture.repository
            .items = [fixture.local(id: "pending")]
        let page = try fixture.resolve(fixture.wrapper())
        XCTAssertEqual(page.transactions.map(\.transactionId), ["pending"])
        XCTAssertEqual(page.transactions.first?.status, .pending)
    }

    func testLaterPageDoesNotFetchOrRepeatLocalTransactions() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); fixture.repository
            .items = [fixture.local(id: "pending")]
        let page = try fixture.resolve(
            fixture.wrapper(context: ["endCursor": "old"]),
            nodes: [fixture.transfer()]
        )
        XCTAssertEqual(
            page.transactions.map(\.transactionId),
            ["tx"]
        ); XCTAssertEqual(fixture.repository.fetches, 0)
    }

    func testRemoteCopyReplacesMatchingLocalPendingHash() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); fixture.repository
            .items = [fixture.local(id: "tx")]
        let page = try fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()])
        XCTAssertEqual(page.transactions.map(\.transactionId), ["tx"])
        XCTAssertEqual(page.transactions.first?.status, .commited); XCTAssertEqual(
            fixture.repository.deleted,
            ["tx"]
        )
    }

    func testUnmatchedOldPendingTransactionSurvivesNewerRemoteHistory() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        fixture.repository.items = [fixture.local(id: "old", timestamp: 1_699_999_999)]
        let page = try fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()])
        XCTAssertEqual(page.transactions.map(\.transactionId), ["old", "tx"])
        XCTAssertTrue(fixture.repository.deleted.isEmpty)
    }

    func testNewerPendingLocalTransactionRemainsAheadOfRemoteHistory() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); fixture.repository
            .items = [fixture.local(id: "pending")]
        let page = try fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()])
        XCTAssertEqual(
            page.transactions.map(\.transactionId),
            ["pending", "tx"]
        ); XCTAssertTrue(fixture.repository.deleted.isEmpty)
    }

    func testOutgoingTransferMapsPrecisionFeePeerAndTimestamp() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let transaction = try XCTUnwrap(
            fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer()]).transactions
                .first
        )
        XCTAssertEqual(
            transaction.amount.decimalValue,
            Decimal(string: "123.45")
        ); XCTAssertEqual(
            transaction.fees.first?.amount.decimalValue,
            Decimal(string: "0.25")
        )
        XCTAssertEqual(
            transaction.type,
            TransactionType.outgoing.rawValue
        ); XCTAssertEqual(transaction.peerName, fixture.peer)
        XCTAssertEqual(transaction.assetId, fixture.asset.id); XCTAssertEqual(
            transaction.timestamp,
            1_700_000_000
        )
    }

    func testIncomingTransferMapsSenderAsPeer() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let transaction = try XCTUnwrap(
            fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer(incoming: true)])
                .transactions.first
        )
        XCTAssertEqual(
            transaction.type,
            TransactionType.incoming.rawValue
        ); XCTAssertEqual(transaction.peerName, fixture.peer)
    }

    func testFailedTransferRemainsVisibleAsRejected() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let transaction = try XCTUnwrap(
            fixture.resolve(fixture.wrapper(), nodes: [fixture.transfer(success: false)])
                .transactions.first
        )
        XCTAssertEqual(transaction.status, .rejected); XCTAssertEqual(
            transaction.amount.decimalValue,
            Decimal(string: "123.45")
        )
    }

    func testRewardPreservesAmountAndEraDetails() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let node: [String: Any] = [
            "id": "reward",
            "timestamp": "1700000000",
            "address": fixture.owner,
            "reward": ["amount": "250", "isReward": true, "era": 19]
        ]
        let transaction = try XCTUnwrap(fixture.resolve(fixture.wrapper(), nodes: [node]).transactions.first)
        XCTAssertEqual(transaction.type, TransactionType.reward.rawValue); XCTAssertEqual(
            transaction.amount.decimalValue,
            Decimal(string: "2.5")
        )
        XCTAssertEqual(transaction.details, "#19"); XCTAssertTrue(transaction.fees.isEmpty)
    }

    func testSlashPreservesAmountAndEraDetails() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let node: [String: Any] = [
            "id": "reward",
            "timestamp": "1700000000",
            "address": fixture.owner,
            "reward": ["amount": "250", "isReward": false, "era": 19]
        ]
        let transaction = try XCTUnwrap(fixture.resolve(fixture.wrapper(), nodes: [node]).transactions.first)
        XCTAssertEqual(transaction.type, TransactionType.slash.rawValue); XCTAssertEqual(
            transaction.amount.decimalValue,
            Decimal(string: "2.5")
        )
        XCTAssertEqual(transaction.details, "#19"); XCTAssertTrue(transaction.fees.isEmpty)
    }

    func testExtrinsicKeepsFailureAndCallIdentity() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let node: [String: Any] = [
            "id": "extrinsic",
            "timestamp": "1700000000",
            "address": fixture.owner,
            "extrinsic": ["hash": "hash", "module": "staking", "call": "bond", "fee": "25", "success": false]
        ]
        let transaction = try XCTUnwrap(fixture.resolve(fixture.wrapper(), nodes: [node]).transactions.first)
        XCTAssertEqual(
            transaction.type,
            TransactionType.extrinsic.rawValue
        ); XCTAssertEqual(transaction.status, .rejected)
        XCTAssertEqual(transaction.peerFirstName, "staking"); XCTAssertEqual(transaction.peerLastName, "bond")
    }

    func testUnknownRemoteRecordRemainsPendingWithoutInventedAmount() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let node: [String: Any] = ["id": "unknown", "timestamp": "1700000000", "address": fixture.owner]
        let transaction = try XCTUnwrap(fixture.resolve(fixture.wrapper(), nodes: [node]).transactions.first)
        XCTAssertEqual(transaction.type, "UNKNOWN"); XCTAssertEqual(
            transaction.status,
            .pending
        ); XCTAssertEqual(transaction.amount.decimalValue, 0)
    }

    func testAssetTaggedTransfersAreExcludedFromNativeAssetHistory() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); var node = fixture.transfer()
        var transfer = try XCTUnwrap(node["transfer"] as? [String: Any]); transfer["assetId"] =
            "0x01"; node["transfer"] = transfer
        XCTAssertTrue(try fixture.resolve(fixture.wrapper(), nodes: [node]).transactions.isEmpty)
    }

    func testRemoteFailureDoesNotDeleteLocalPendingItems() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); fixture.repository
            .items = [fixture.local(id: "pending")]
        let wrapper = fixture.wrapper(); let failure = NSError(domain: "remote", code: 1)
        try fixture.remote(wrapper).result = .failure(failure)
        XCTAssertThrowsError(try fixture.execute(wrapper)) { XCTAssertEqual($0 as NSError, failure) }
        XCTAssertTrue(fixture.repository.deleted.isEmpty)
    }

    func testLocalRepositoryFailurePropagatesInsteadOfDroppingPendingItems() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); let failure = NSError(domain: "local", code: 2)
        fixture.repository.failure = failure
        XCTAssertThrowsError(try fixture.resolve(fixture.wrapper())) { XCTAssertEqual($0 as NSError, failure)
        }
    }

    func testMissingRuntimeCompletesWithProviderError() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); fixture.registry.hasRuntime = false
        XCTAssertThrowsError(try fixture.execute(fixture.wrapper()))
        XCTAssertEqual(fixture.repository.fetches, 0)
    }

    func testMissingEndpointStillReturnsLocalPendingItems() throws {
        let fixture = try SubqueryHistoryPipelineFixture(hasEndpoint: false)
        fixture.repository.items = [fixture.local(id: "pending")]
        let page = try fixture.execute(fixture.wrapper())
        XCTAssertEqual(page.transactions.map(\.transactionId), ["pending"]); XCTAssertNil(page.context)
    }

    func testNoSelectedHistorySourcesDoesNotFetchRemoteOrLocalData() throws {
        let fixture = try SubqueryHistoryPipelineFixture(); let wrapper = fixture.wrapper(filters: [])
        let page = try fixture.execute(wrapper)
        XCTAssertTrue(page.transactions.isEmpty); XCTAssertEqual(fixture.repository.fetches, 0)
        XCTAssertTrue(wrapper.dependencies.isEmpty)
    }

    func testLocalPendingTransactionDoesNotDisableRemoteAssetFiltering() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        fixture.repository.items = [fixture.local(id: "pending")]
        var node = fixture.transfer(); var transfer = try XCTUnwrap(node["transfer"] as? [String: Any])
        transfer["assetId"] = "0x01"; node["transfer"] = transfer
        let page = try fixture.resolve(fixture.wrapper(), nodes: [node])
        XCTAssertEqual(page.transactions.map(\.transactionId), ["pending"])
    }

    func testRemoteExtrinsicHashReplacesPendingWhenEventIdentifierDiffers() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        fixture.repository.items = [fixture.local(id: "pending-hash")]
        var node = fixture.transfer(id: "event-id")
        var transfer = try XCTUnwrap(node["transfer"] as? [String: Any])
        transfer["extrinsicHash"] = "pending-hash"; node["transfer"] = transfer
        let page = try fixture.resolve(fixture.wrapper(), nodes: [node])
        XCTAssertEqual(page.transactions.map(\.transactionId), ["event-id"])
        XCTAssertEqual(fixture.repository.deleted, ["pending-hash"])
    }
}
