@testable import fearless
import Foundation
import XCTest

@MainActor
final class NetworkIssueIndexTests: XCTestCase {
    func testNegativeRowIsIgnoredWhileCurrentFirstRowRemainsActionable() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a")])])
        f.ready(); XCTAssertEqual(f.currentIds, ["a"])
        f.select(-1)
        assertNoAction(f)
        f.select(0)
        XCTAssertEqual(f.router.sheets.count, 1)
        XCTAssertTrue(f.router.sheets.first?.1 === f.view)
    }

    func testRowAtCountIsIgnoredWithoutChangingTheCurrentIssue() throws {
        let f = try NetworkIssueContractFixture(issues: [.missingAccount(chains: [NetworkIssueContractFixture.chain("a")])])
        f.ready(); XCTAssertEqual(f.currentIds, ["a"])
        f.select(1)
        assertNoAction(f)
        f.select(0)
        XCTAssertEqual(f.router.options.count, 1)
        XCTAssertEqual(f.router.options.first?.model.chain.chainId, "a")
    }

    func testStaleRowAfterLiveIssueRemovalCannotSelectAnotherIssue() throws {
        let a = NetworkIssueContractFixture.chain("a"), b = NetworkIssueContractFixture.chain("b")
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [a, b])])
        f.ready(); XCTAssertEqual(f.currentIds, ["a", "b"])
        f.presenter.didReceiveChainsIssues(issues: [.network(chains: [a])])
        XCTAssertEqual(f.currentIds, ["a"])
        f.select(1)
        assertNoAction(f)
        f.select(0)
        XCTAssertEqual(f.router.sheets.count, 1)
    }

    func testEmptySnapshotRejectsOldRowAndLaterLiveSnapshotRemainsActionable() throws {
        let f = try NetworkIssueContractFixture()
        f.ready(); XCTAssertTrue(f.currentIds.isEmpty)
        f.select(0)
        assertNoAction(f)
        f.presenter.didReceiveChainsIssues(issues: [.network(chains: [NetworkIssueContractFixture.chain("a")])])
        XCTAssertEqual(f.currentIds, ["a"])
        f.select(0)
        XCTAssertEqual(f.router.sheets.count, 1)
    }

    func testUnsupportedSectionCannotAliasTheFirstRowInSectionZero() throws {
        let f = try NetworkIssueContractFixture(issues: [.missingAccount(chains: [NetworkIssueContractFixture.chain("a")])])
        f.ready(); XCTAssertEqual(f.currentIds, ["a"])
        f.presenter.didTapCellAction(indexPath: IndexPath(row: 0, section: 1))
        assertNoAction(f)
        f.select(0)
        XCTAssertEqual(f.router.options.count, 1)
        XCTAssertEqual(f.router.options.first?.model.chain.chainId, "a")
    }

    private func assertNoAction(_ f: NetworkIssueContractFixture, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(f.router.sheets.isEmpty, file: file, line: line)
        XCTAssertTrue(f.router.nodes.isEmpty, file: file, line: line)
        XCTAssertTrue(f.router.options.isEmpty, file: file, line: line)
        XCTAssertTrue(f.input.muted.isEmpty, file: file, line: line)
        XCTAssertTrue(f.input.unused.isEmpty, file: file, line: line)
    }
}
