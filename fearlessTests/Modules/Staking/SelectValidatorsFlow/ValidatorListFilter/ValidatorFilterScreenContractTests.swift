import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class ValidatorFilterScreenContractTests: XCTestCase {
    func testLoadingRequestsOneModelWithoutApplyingOrResetting() throws {
        let f = try ValidatorFilterScreenFixture()
        f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.setups, 1)
        XCTAssertEqual(f.output.applied, 0)
        XCTAssertEqual(f.output.resets, 0)
        XCTAssertTrue(f.output.toggled.isEmpty)
        XCTAssertTrue(f.output.selected.isEmpty)
    }

    func testUnboundScreenCannotApplyOrResetFilters() throws {
        let f = try ValidatorFilterScreenFixture()
        XCTAssertFalse(f.layout.applyButton.isEnabled)
        XCTAssertFalse(try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem).isEnabled)
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 0), 0)
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 1), 0)
    }

    func testFilterAndSortSectionsKeepIndependentRowCounts() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind(f.model(filterRows: 1, sortRows: 3))
        XCTAssertEqual(f.screen.numberOfSections(in: f.table), 2)
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 0), 1)
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 1), 3)
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 2), 0)
    }

    func testAbsentFilterModelKeepsSortSectionAvailable() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind(f.model(filters: false))
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 0), 0)
        XCTAssertNil(f.screen.tableView(f.table, viewForHeaderInSection: 0))
        XCTAssertEqual(f.screen.tableView(f.table, heightForHeaderInSection: 0), .leastNormalMagnitude)
        XCTAssertEqual(f.screen.tableView(f.table, numberOfRowsInSection: 1), 2)
        XCTAssertEqual(f.screen.tableView(f.table, heightForHeaderInSection: 1), 28)
    }

    func testNativeHeadersDisplaySeparateModelTitles() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        let filter = try XCTUnwrap(f.screen.tableView(f.table, viewForHeaderInSection: 0) as? IconTitleHeaderView)
        let sort = try XCTUnwrap(f.screen.tableView(f.table, viewForHeaderInSection: 1) as? IconTitleHeaderView)
        XCTAssertEqual(filter.titleView.title, "Exclude validators")
        XCTAssertEqual(sort.titleView.title, "Order validators")
        XCTAssertNil(f.screen.tableView(f.table, viewForHeaderInSection: 2))
    }

    func testEmptySectionTitlesDoNotCreateBlankHeaderViews() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind(f.model(filterTitle: "", sortTitle: ""))
        XCTAssertNil(f.screen.tableView(f.table, viewForHeaderInSection: 0))
        XCTAssertNil(f.screen.tableView(f.table, viewForHeaderInSection: 1))
    }

    func testEmptySectionsCollapseHeaderAndFooterSpacing() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind(f.model(filterRows: 0, sortRows: 0))
        for section in 0 ... 2 {
            XCTAssertEqual(f.screen.tableView(f.table, heightForHeaderInSection: section), .leastNormalMagnitude)
            XCTAssertEqual(f.screen.tableView(f.table, heightForFooterInSection: section), .leastNormalMagnitude)
        }
    }

    func testNativeFilterCellsDisplayIndependentLabelsAndSwitches() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        f.show()
        let first = try f.filterCell(0)
        let second = try f.filterCell(1)
        XCTAssertEqual(first.titleLabel.text, "Filter 0")
        XCTAssertEqual(first.subtitleLabel.text, "Detail 0")
        XCTAssertTrue(first.switchView.isOn)
        XCTAssertEqual(second.titleLabel.text, "Filter 1")
        XCTAssertEqual(second.subtitleLabel.text, "Detail 1")
        XCTAssertFalse(second.switchView.isOn)
    }

    func testNativeSortCellsShowOnlySelectedChoiceIndicator() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        f.show()
        XCTAssertEqual(try f.sortCell(0).titleLabel.text, "Sort 0")
        XCTAssertFalse(try f.sortCell(0).selectionImageView.isHidden)
        XCTAssertEqual(try f.sortCell(1).titleLabel.text, "Sort 1")
        XCTAssertTrue(try f.sortCell(1).selectionImageView.isHidden)
    }

    func testNativeSwitchEventForwardsItsVisibleRowOnce() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        f.show()
        let cell = try f.filterCell(1)
        cell.switchView.setOn(true, animated: false)
        cell.switchView.sendActions(for: .valueChanged)
        XCTAssertEqual(f.output.toggled, [1])
        XCTAssertTrue(f.output.selected.isEmpty)
        XCTAssertEqual(f.output.applied, 0)
    }

    func testDetachedSwitchCellCannotToggleAnUnrelatedRow() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        let detached = SwitchTableViewCell(style: .default, reuseIdentifier: nil)
        detached.delegate = f.screen
        detached.switchView.sendActions(for: .valueChanged)
        XCTAssertTrue(f.output.toggled.isEmpty)
    }

    func testSelectingFilterRowDoesNotSelectSortOrToggleSwitch() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        f.screen.tableView(f.table, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertTrue(f.output.selected.isEmpty)
        XCTAssertTrue(f.output.toggled.isEmpty)
    }

    func testSelectingSortRowForwardsIndexAndClearsTableSelection() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        f.show()
        let index = IndexPath(row: 1, section: 1)
        f.table.selectRow(at: index, animated: false, scrollPosition: .none)
        f.screen.tableView(f.table, didSelectRowAt: index)
        XCTAssertEqual(f.output.selected, [1])
        XCTAssertTrue(f.output.toggled.isEmpty)
        XCTAssertNil(f.table.indexPathForSelectedRow)
    }

    func testApplyAndResetAvailabilityAreIndependent() throws {
        let f = try ValidatorFilterScreenFixture()
        let reset = try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem)
        for canApply in [false, true] {
            for canReset in [false, true] {
                f.bind(f.model(canApply: canApply, canReset: canReset))
                XCTAssertEqual(f.layout.applyButton.isEnabled, canApply)
                XCTAssertEqual(reset.isEnabled, canReset)
            }
        }
    }

    func testNativeApplyButtonForwardsOneApplyIntent() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        f.layout.applyButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.applied, 1)
        XCTAssertEqual(f.output.resets, 0)
    }

    func testNativeResetItemForwardsOneResetIntent() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        let item = try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem)
        let action = try XCTUnwrap(item.action)
        XCTAssertTrue(UIApplication.shared.sendAction(action, to: item.target, from: item, for: nil))
        XCTAssertEqual(f.output.resets, 1)
        XCTAssertEqual(f.output.applied, 0)
    }

    func testRebindingRemovesOldFilterRowsWithoutSendingToggleEvents() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind()
        f.show()
        XCTAssertNotNil(f.table.cellForRow(at: IndexPath(row: 1, section: 0)))
        f.bind(f.model(filters: false, sortRows: 1, canApply: false, canReset: false))
        XCTAssertEqual(f.table.numberOfRows(inSection: 0), 0)
        XCTAssertEqual(f.table.numberOfRows(inSection: 1), 1)
        XCTAssertTrue(f.output.toggled.isEmpty)
        XCTAssertFalse(f.layout.applyButton.isEnabled)
    }

    func testLocalizationBeforeLoadingDoesNotCreateViewOrRequestModel() throws {
        let f = try ValidatorFilterScreenFixture(load: false)
        f.screen.applyLocalization()
        XCTAssertFalse(f.screen.isViewLoaded)
        XCTAssertEqual(f.output.setups, 0)
    }

    func testLocalizationKeepsRowsAvailabilityAndActionMultiplicity() throws {
        let f = try ValidatorFilterScreenFixture()
        f.bind(f.model(canApply: true, canReset: false))
        f.screen.applyLocalization()
        f.screen.applyLocalization()
        XCTAssertEqual(f.screen.title, R.string.localizable.walletFiltersTitle(preferredLanguages: ["en"]))
        XCTAssertEqual(f.screen.navigationItem.rightBarButtonItem?.title, R.string.localizable.commonReset(preferredLanguages: ["en"]))
        XCTAssertEqual(f.layout.applyButton.imageWithTitleView?.title, R.string.localizable.commonApply(preferredLanguages: ["en"]))
        XCTAssertEqual(f.table.numberOfRows(inSection: 0), 2)
        XCTAssertTrue(f.layout.applyButton.isEnabled)
        XCTAssertFalse(try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem).isEnabled)
        f.layout.applyButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.applied, 1)
        XCTAssertEqual(f.output.setups, 1)
    }

    func testReusedSortCellReplacesTitleAndSelectionState() {
        let cell = ValidatorListFilterSortCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: SelectableViewModel(underlyingViewModel: TitleWithSubtitleViewModel(title: "Old", subtitle: ""), selectable: true))
        cell.bind(viewModel: SelectableViewModel(underlyingViewModel: TitleWithSubtitleViewModel(title: "New", subtitle: ""), selectable: false))
        XCTAssertEqual(cell.titleLabel.text, "New")
        XCTAssertTrue(cell.selectionImageView.isHidden)
    }

    func testLongSortTitleCannotOverlapSelectionIndicator() {
        let cell = ValidatorListFilterSortCell(style: .default, reuseIdentifier: nil)
        cell.frame = CGRect(x: 0, y: 0, width: 320, height: 58)
        cell.bind(viewModel: SelectableViewModel(underlyingViewModel: TitleWithSubtitleViewModel(title: "A very long validator sorting choice that must truncate before the selected indicator", subtitle: ""), selectable: true))
        cell.layoutIfNeeded()
        cell.contentView.layoutIfNeeded()
        XCTAssertGreaterThan(cell.titleLabel.frame.width, 0)
        XCTAssertGreaterThan(cell.selectionImageView.frame.width, 0)
        XCTAssertLessThanOrEqual(cell.titleLabel.frame.maxX, cell.selectionImageView.frame.minX - UIConstants.bigOffset + 0.5)
    }
}
