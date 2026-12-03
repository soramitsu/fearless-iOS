import XCTest
@testable import fearless

final class HistoryMergeContractTests: XCTestCase {
    private func remote(
        _ fixture: SubqueryHistoryPipelineFixture, id: String = "remote", timestamp: Int64 = 100
    ) throws -> SubqueryHistoryElement {
        var node = fixture.transfer(id: id); node["timestamp"] = String(timestamp)
        return try JSONDecoder().decode(
            SubqueryHistoryElement.self, from: JSONSerialization.data(withJSONObject: node)
        )
    }

    private func checkBoth(
        _ fixture: SubqueryHistoryPipelineFixture, remote: [WalletRemoteHistoryItemProtocol] = [],
        local: [TransactionHistoryItem], expected: [String], deleted: [String] = [],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let manager = TransactionHistoryMergeManager(
            address: fixture.owner, chain: fixture.chain, asset: fixture.asset
        )
        for result in [manager.merge(subscanItems: remote, localItems: local),
                       manager.merge(subqueryItems: remote, localItems: local)] {
            XCTAssertEqual(result.historyItems.map(\.transactionId), expected, file: file, line: line)
            XCTAssertEqual(result.identifiersToRemove, deleted, file: file, line: line)
        }
    }

    func testOlderUnmatchedPendingItemSurvives() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        checkBoth(
            fixture,
            remote: [try remote(fixture)],
            local: [fixture.local(id: "pending", timestamp: 1)],
            expected: ["pending", "remote"]
        )
    }

    func testMatchingRemoteHashReplacesPending() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        checkBoth(
            fixture,
            remote: [try remote(fixture)],
            local: [fixture.local(id: "remote", timestamp: 1)],
            expected: ["remote"],
            deleted: ["remote"]
        )
    }

    func testOlderCommittedLocalItemIsPruned() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        checkBoth(
            fixture,
            remote: [try remote(fixture)],
            local: [fixture.local(id: "committed", timestamp: 1, status: .success)],
            expected: ["remote"],
            deleted: ["committed"]
        )
    }

    func testNewerCommittedLocalItemIsRetained() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        checkBoth(
            fixture,
            remote: [try remote(fixture)],
            local: [fixture.local(id: "committed", timestamp: 200, status: .success)],
            expected: ["committed", "remote"]
        )
    }

    func testPendingPrecedesNewerCommittedRegardlessOfInputOrder() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let pending = fixture.local(id: "pending", timestamp: 1)
        let committed = fixture.local(id: "committed", timestamp: 200, status: .success)
        for items in [[pending, committed], [committed, pending]] {
            checkBoth(fixture, local: items, expected: ["pending", "committed"])
        }
    }

    func testPendingPrecedesNewerFailedRegardlessOfInputOrder() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let pending = fixture.local(id: "pending", timestamp: 1)
        let failed = fixture.local(id: "failed", timestamp: 200, status: .failed)
        for items in [[pending, failed], [failed, pending]] {
            checkBoth(fixture, local: items, expected: ["pending", "failed"])
        }
    }

    func testPendingItemsUseDescendingTimestamp() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        checkBoth(fixture, local: [fixture.local(id: "old", timestamp: 1),
                                   fixture.local(id: "new", timestamp: 200)], expected: ["new", "old"])
    }

    func testCleanupUsesOldestRemoteTimestampEvenWhenCategoriesAreUnsorted() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        checkBoth(
            fixture,
            remote: [try remote(fixture, id: "old", timestamp: 100),
                     try remote(fixture, id: "new", timestamp: 300)],
            local: [fixture.local(id: "middle", timestamp: 200, status: .success)],
            expected: ["new", "middle", "old"]
        )
    }

    func testEmptyRemotePageDoesNotPruneCommittedLocalHistory() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        checkBoth(
            fixture,
            local: [fixture.local(id: "committed", timestamp: 1, status: .success)],
            expected: ["committed"]
        )
    }

    func testEqualBoundaryTimestampDoesNotPruneLocalHistory() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let manager = TransactionHistoryMergeManager(
            address: fixture.owner, chain: fixture.chain, asset: fixture.asset
        )
        let item = fixture.local(id: "committed", timestamp: 100, status: .success)
        for result in [manager.merge(subscanItems: [try remote(fixture)], localItems: [item]),
                       manager.merge(subqueryItems: [try remote(fixture)], localItems: [item])] {
            XCTAssertEqual(Set(result.historyItems.map(\.transactionId)), ["committed", "remote"])
            XCTAssertTrue(result.identifiersToRemove.isEmpty)
        }
    }

    func testMixedLocalAndRemoteHistoryIsSortedByTimestamp() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        checkBoth(
            fixture,
            remote: [try remote(fixture, id: "older", timestamp: 10),
                     try remote(fixture, id: "newer", timestamp: 30)],
            local: [fixture.local(id: "middle", timestamp: 20, status: .success)],
            expected: ["newer", "middle", "older"]
        )
    }

    func testCommittedLocalBlockNumberTakesPrecedenceOverTimestamp() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        checkBoth(
            fixture,
            local: [fixture.local(id: "block1", timestamp: 200, status: .success, blockNumber: 1),
                    fixture.local(
                        id: "block2",
                        timestamp: 100,
                        status: .success,
                        blockNumber: 2
                    )],
            expected: ["block2", "block1"]
        )
    }
}
