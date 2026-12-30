import UIKit
import XCTest
@testable import fearless

@MainActor
final class NftFilterInteractionContractTests: XCTestCase {
    func testRealGraphSetupRendersEveryInitialChoiceWithoutApplyingIt() throws {
        let fixture = try NftFilterContractFixture()
        let table = fixture.view.rootView.tableView
        XCTAssertEqual(fixture.view.numberOfSections(in: table), 1)
        XCTAssertEqual(fixture.view.tableView(table, numberOfRowsInSection: 0), 2)
        XCTAssertFalse(table.isHidden)
        XCTAssertTrue(try fixture.cell(row: 0).filterValueSwitch.isOn)
        XCTAssertFalse(try fixture.cell(row: 1).filterValueSwitch.isOn)
        XCTAssertTrue(fixture.output.applied.isEmpty)
    }

    func testTurningOnAirdropsPreservesTheIndependentSpamSelection() throws {
        let fixture = try NftFilterContractFixture()
        try fixture.toggle(row: 1, on: true)
        XCTAssertEqual(try fixture.appliedSelection(), ["SPAM": true, "AIRDROPS": true])
    }

    func testTurningOffSpamPreservesTheIndependentAirdropSelection() throws {
        let fixture = try NftFilterContractFixture()
        try fixture.toggle(row: 0, on: false)
        XCTAssertEqual(try fixture.appliedSelection(), ["SPAM": false, "AIRDROPS": false])
    }

    func testOppositeEditsAreAppliedTogetherWhenScreenDisappears() throws {
        let fixture = try NftFilterContractFixture()
        try fixture.toggle(row: 0, on: false)
        try fixture.toggle(row: 1, on: true)
        XCTAssertTrue(fixture.output.applied.isEmpty)
        fixture.view.viewWillDisappear(false)
        XCTAssertEqual(fixture.output.applied.count, 1)
        XCTAssertEqual(NftFilterContractFixture.selections(fixture.output.applied[0]), [
            "SPAM": false, "AIRDROPS": true
        ])
    }

    func testCloseButtonRoutesTheCurrentControllerOnce() throws {
        let fixture = try NftFilterContractFixture()
        fixture.view.loadViewIfNeeded()
        fixture.view.rootView.closeButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.router.closed, [ObjectIdentifier(fixture.view)])
        XCTAssertTrue(fixture.output.applied.isEmpty)
    }

    func testReboundCellRetainsTheUsersEnabledAirdropChoice() throws {
        let fixture = try NftFilterContractFixture()
        try fixture.toggle(row: 1, on: true)
        fixture.view.rootView.tableView.reloadData()
        XCTAssertTrue(
            try fixture.cell(row: 1).filterValueSwitch.isOn,
            "Cell reuse must render the current filter choice"
        )
        XCTAssertEqual(try fixture.appliedSelection()["AIRDROPS"], true)
    }

    func testReboundCellRetainsTheUsersDisabledSpamChoice() throws {
        let fixture = try NftFilterContractFixture()
        try fixture.toggle(row: 0, on: false)
        fixture.view.rootView.tableView.reloadData()
        XCTAssertFalse(
            try fixture.cell(row: 0).filterValueSwitch.isOn,
            "Cell reuse must not restore the initial enabled value"
        )
        XCTAssertEqual(try fixture.appliedSelection()["SPAM"], false)
    }

    func testReusedCellCannotKeepSendingChangesToItsOldFilter() throws {
        let fixture = try NftFilterContractFixture()
        let cell = try fixture.cell(row: 0)
        cell.prepareForReuse()
        cell.filterValueSwitch.isOn = false
        cell.filterValueSwitch.sendActions(for: .valueChanged)
        XCTAssertEqual(try fixture.appliedSelection(), ["SPAM": true, "AIRDROPS": false])
    }

    func testRepeatedBindingDoesNotDuplicateAnEditCallback() {
        let output = NftFilterEditCounter()
        let model = SwitchFilterTableCellViewModel(id: "one", title: "One", enabled: false, delegate: output)
        let cell = SwitchFilterTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(to: model)
        cell.bind(to: model)
        cell.filterValueSwitch.isOn = true
        cell.filterValueSwitch.sendActions(for: .valueChanged)
        XCTAssertEqual(output.ids, ["one"])
        XCTAssertEqual(output.values, [true])
    }

    func testInputValueSnapshotIsNotMutatedByEditingTheScreen() throws {
        let original = NftFilterContractFixture.filters()
        let fixture = try NftFilterContractFixture(filters: original)
        try fixture.toggle(row: 0, on: false)
        XCTAssertEqual(NftFilterContractFixture.selections(original), ["SPAM": true, "AIRDROPS": false])
        XCTAssertEqual(try fixture.appliedSelection()["SPAM"], false)
    }

    func testDiscardedModuleOutputDoesNotPreventFurtherEditing() throws {
        let fixture = try NftFilterContractFixture()
        fixture.presenter.moduleOutput = nil
        try fixture.toggle(row: 1, on: true)
        fixture.presenter.willDisappear()
        XCTAssertTrue(fixture.output.applied.isEmpty)
        fixture.presenter.moduleOutput = fixture.output
        XCTAssertEqual(try fixture.appliedSelection()["AIRDROPS"], true)
    }
}

final class NftFilterEditCounter: SwitchFilterTableCellViewModelDelegate {
    var ids: [String] = []
    var values: [Bool] = []
    func filterStateChanged(filterId: String, selected: Bool) {
        ids.append(filterId)
        values.append(selected)
    }
}
