import UIKit
import XCTest
@testable import fearless

@MainActor
final class NftFilterStateContractTests: XCTestCase {
    func testLoadingAndEmptyStatesHideOldRowsAndLoadedStateRestoresThem() throws {
        let fixture = try NftFilterContractFixture()
        let table = fixture.view.rootView.tableView
        for state: FiltersViewState in [.loading, .empty] {
            fixture.view.didReceive(state: state)
            XCTAssertTrue(table.isHidden)
            XCTAssertEqual(fixture.view.numberOfSections(in: table), 0)
            XCTAssertEqual(fixture.view.tableView(table, numberOfRowsInSection: 0), 0)
            XCTAssertNil(fixture.view.tableView(table, viewForHeaderInSection: 0))
            XCTAssertEqual(fixture.view.tableView(table, heightForHeaderInSection: 0), 0)
        }
        fixture.interactor.setup()
        XCTAssertFalse(table.isHidden)
        XCTAssertEqual(fixture.view.numberOfSections(in: table), 1)
    }

    func testMultipleSectionsKeepTheirTitlesAndOwnRows() throws {
        let fixture = try NftFilterContractFixture(filters: [
            FilterSet(title: "First", items: [NftCollectionFilter(type: .spam)]),
            FilterSet(title: "Second", items: [NftCollectionFilter(type: .airdrop)])
        ])
        let table = fixture.view.rootView.tableView
        XCTAssertEqual(fixture.view.numberOfSections(in: table), 2)
        for (section, title) in ["First", "Second"].enumerated() {
            XCTAssertEqual(fixture.view.tableView(table, numberOfRowsInSection: section), 1)
            let header = try XCTUnwrap(fixture.view.tableView(table, viewForHeaderInSection: section)
                as? FilterSectionHeaderView)
            XCTAssertEqual(header.titleLabel.text, title)
            XCTAssertEqual(fixture.view.tableView(table, heightForHeaderInSection: section), 40)
        }
        XCTAssertNotEqual(
            try fixture.cell(row: 0).filterTitleLabel.text,
            try fixture.cell(row: 0, section: 1).filterTitleLabel.text
        )
    }

    func testUntitledSectionsDoNotReserveEmptyHeaderSpace() throws {
        let fixture = try NftFilterContractFixture(filters: [
            FilterSet(title: nil, items: []), FilterSet(title: "", items: [])
        ])
        for section in 0 ..< 2 {
            XCTAssertEqual(fixture.view.tableView(
                fixture.view.rootView.tableView,
                heightForHeaderInSection: section
            ), 0)
        }
    }

    func testNonSwitchItemsCannotCreateEditableRowsOrChangeTheStoredItems() throws {
        let filters = [FilterSet(title: "Mixed", items: [
            NftFilterNonSwitchItem(), NftCollectionFilter(type: .spam, selected: true)
        ])]
        let fixture = try NftFilterContractFixture(filters: filters)
        XCTAssertEqual(fixture.view.tableView(fixture.view.rootView.tableView, numberOfRowsInSection: 0), 1)
        fixture.interactor.switchFilterState(id: "informational", selected: false) { XCTAssertTrue($0) }
        fixture.interactor.applyFilters()
        let stored = try XCTUnwrap(fixture.output.applied.last?.first?.items)
        XCTAssertEqual(stored.count, 2)
        XCTAssertTrue(stored[0] is NftFilterNonSwitchItem)
        XCTAssertEqual((stored[1] as? NftCollectionFilter)?.selected, true)
    }

    func testUnknownIdentifierDoesNotAlterAnySelectionAndReportsExistingSelection() throws {
        let fixture = try NftFilterContractFixture()
        var completions: [Bool] = []
        fixture.interactor.switchFilterState(id: "missing", selected: false) { completions.append($0) }
        XCTAssertEqual(completions, [true])
        XCTAssertEqual(try fixture.appliedSelection(), ["SPAM": true, "AIRDROPS": false])
    }

    func testDisablingTheFinalSelectionReportsNoRemainingSelection() throws {
        let fixture = try NftFilterContractFixture()
        var completions: [Bool] = []
        fixture.interactor.switchFilterState(id: "SPAM", selected: false) { completions.append($0) }
        XCTAssertEqual(completions, [false])
    }

    func testEmptyFiltersCanBePresentedAndAppliedWithoutInventingRows() throws {
        let fixture = try NftFilterContractFixture(filters: [])
        XCTAssertEqual(fixture.view.numberOfSections(in: fixture.view.rootView.tableView), 0)
        fixture.interactor.switchFilterState(id: "missing", selected: true) { XCTAssertFalse($0) }
        fixture.interactor.applyFilters()
        XCTAssertEqual(fixture.output.applied.count, 1)
        XCTAssertTrue(fixture.output.applied[0].isEmpty)
    }

    func testLocalizationChangeUpdatesTheActualScreenLocale() throws {
        let fixture = try NftFilterContractFixture()
        XCTAssertEqual(fixture.view.rootView.locale.identifier, "en")
        let expectedTitle = R.string.localizable.nftsFiltersTitle(preferredLanguages: ["vi"])
        XCTAssertNotEqual(expectedTitle, fixture.view.rootView.navigationBar.titleLabel.text)
        fixture.locale.selectedLocalization = "vi"
        XCTAssertEqual(fixture.view.rootView.locale.identifier, "vi")
        XCTAssertEqual(fixture.view.rootView.navigationBar.titleLabel.text, expectedTitle)
        XCTAssertTrue(fixture.output.applied.isEmpty)
    }

    func testPublicAssemblyWiresInitialFiltersThroughTheActualScreen() throws {
        let output = NftFilterContractOutput()
        let module = try XCTUnwrap(NftFiltersAssembly.configureModule(
            filters: NftFilterContractFixture.filters(), moduleOutput: output
        ))
        let view = try XCTUnwrap(module as? NftFiltersViewController)
        view.loadViewIfNeeded()
        XCTAssertEqual(view.modalPresentationStyle, .custom)
        XCTAssertEqual(view.numberOfSections(in: view.rootView.tableView), 1)
        view.viewWillDisappear(false)
        XCTAssertEqual(output.applied.count, 1)
        XCTAssertEqual(NftFilterContractFixture.selections(output.applied[0]), [
            "SPAM": true, "AIRDROPS": false
        ])
    }

    func testSetupAgainReconstructsRowsFromCurrentSelections() throws {
        let fixture = try NftFilterContractFixture()
        try fixture.toggle(row: 0, on: false)
        try fixture.toggle(row: 1, on: true)
        fixture.interactor.setup()
        XCTAssertFalse(try fixture.cell(row: 0).filterValueSwitch.isOn)
        XCTAssertTrue(try fixture.cell(row: 1).filterValueSwitch.isOn)
    }
}
