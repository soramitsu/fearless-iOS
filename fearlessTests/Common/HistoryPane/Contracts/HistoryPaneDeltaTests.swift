import UIKit
import XCTest
@testable import fearless

@MainActor
final class HistoryPaneDeltaTests: XCTestCase {
    func testSectionInsertionCreatesVisibleRowsAndPreservesTheExistingSection() throws {
        let fixture = try HistoryPaneFixture()
        let existing = HistoryPaneModels.section("Yesterday", ["older"])
        fixture.reload([existing])
        let inserted = HistoryPaneModels.section("Today", ["newer"])
        fixture.update([inserted, existing], changes: [.insert(index: 0, newSection: inserted)])
        XCTAssertEqual(fixture.table.numberOfSections, 2)
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 1), 1)
        XCTAssertEqual(try fixture.cell(row: 0).addressLabel.text, "Address newer")
        XCTAssertEqual(try fixture.cell(row: 0, section: 1).addressLabel.text, "Address older")
        let header = try XCTUnwrap(fixture.view.tableView(
            fixture.table, viewForHeaderInSection: 0
        ) as? WalletTransactionHistoryTableSectionHeader)
        XCTAssertEqual(header.label.text, "TODAY")
    }

    func testSectionDeletionMovesTheRetainedRowsToTheirNewSectionIndex() throws {
        let fixture = try HistoryPaneFixture()
        let removed = HistoryPaneModels.section("Today", ["removed"])
        let retained = HistoryPaneModels.section("Yesterday", ["retained"])
        fixture.reload([removed, retained])
        fixture.update([retained], changes: [.delete(index: 0, oldSection: removed)])
        XCTAssertEqual(fixture.table.numberOfSections, 1)
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(try fixture.cell(row: 0).addressLabel.text, "Address retained")
    }

    func testRowInsertionUpdatesTheRealTableAndKeepsRowsInPresentationOrder() throws {
        let fixture = try HistoryPaneFixture()
        fixture.reload([HistoryPaneModels.section("Today", ["first", "third"])])
        let updated = HistoryPaneModels.section("Today", ["first", "second", "third"])
        let inserted = try XCTUnwrap(updated.items.dropFirst().first)
        fixture.update([updated], changes: [
            .update(index: 0, itemChange: .insert(index: 1, new: inserted), section: updated)
        ])
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 0), 3)
        XCTAssertEqual(try fixture.cell(row: 0).addressLabel.text, "Address first")
        XCTAssertEqual(try fixture.cell(row: 1).addressLabel.text, "Address second")
        XCTAssertEqual(try fixture.cell(row: 2).addressLabel.text, "Address third")
    }

    func testRowUpdateRebindsAnAlreadyVisiblePendingTransaction() throws {
        let fixture = try HistoryPaneFixture()
        let old = HistoryPaneModels.row("pending", status: .pending)
        fixture.reload([WalletTransactionHistorySection(title: "Today", items: [old])])
        XCTAssertEqual(try fixture.cell(row: 0).transactionAmountLabel.textColor, R.color.colorWhite16())
        let replacement = HistoryPaneModels.row("confirmed")
        let updated = WalletTransactionHistorySection(title: "Today", items: [replacement])
        fixture.update([updated], changes: [
            .update(index: 0, itemChange: .update(index: 0, old: old, new: replacement), section: updated)
        ])
        let visible = try fixture.cell(row: 0)
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(visible.addressLabel.text, "Address confirmed")
        XCTAssertEqual(visible.transactionAmountLabel.text, "confirmed DOT")
        XCTAssertEqual(visible.transactionAmountLabel.textColor, R.color.colorGreen())
        fixture.table.delegate?.tableView?(fixture.table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(fixture.output.selectedIds, ["confirmed"])
    }

    func testRowDeletionUpdatesTheVisibleCellAndSelectionIdentity() throws {
        let fixture = try HistoryPaneFixture()
        let previous = HistoryPaneModels.section("Today", ["removed", "retained"])
        let removed = try XCTUnwrap(previous.items.first)
        fixture.reload([previous])
        let updated = HistoryPaneModels.section("Today", ["retained"])
        fixture.update([updated], changes: [
            .update(index: 0, itemChange: .delete(index: 0, old: removed), section: updated)
        ])
        XCTAssertEqual(fixture.table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(try fixture.cell(row: 0).addressLabel.text, "Address retained")
        fixture.table.delegate?.tableView?(fixture.table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(fixture.output.selectedIds, ["retained"])
    }

    func testDeletingTheFinalSectionShowsEmptyHistoryWithoutAStaleRow() throws {
        let fixture = try HistoryPaneFixture()
        let previous = HistoryPaneModels.section("Today", ["last"])
        fixture.reload([previous])
        fixture.update([], changes: [.delete(index: 0, oldSection: previous)])
        XCTAssertEqual(fixture.table.numberOfSections, 0)
        XCTAssertTrue(fixture.table.isHidden)
        XCTAssertTrue(fixture.view.shouldDisplayEmptyState)
        XCTAssertNil(fixture.table.cellForRow(at: IndexPath(row: 0, section: 0)))
    }
}
