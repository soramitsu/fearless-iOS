import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ValidatorSearchScreenContractTests: XCTestCase {
    func testLocalizationBeforeLoadingDoesNotConstructScreenOrRunSetup() throws {
        let f = try ValidatorSearchScreenFixture(load: false); f.screen.applyLocalization()
        XCTAssertFalse(f.screen.isViewLoaded); XCTAssertTrue(f.output.events.isEmpty)
    }

    func testNativeLoadConnectsTableAndSearchAndSetsUpOnce() throws {
        let f = try ValidatorSearchScreenFixture(); f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.events, ["setup"])
        XCTAssertTrue(f.screen.rootView.tableView.dataSource === f.screen)
        XCTAssertTrue(f.screen.rootView.tableView.delegate === f.screen)
        XCTAssertTrue(f.screen.rootView.searchField.delegate === f.screen)
        XCTAssertEqual(f.screen.tableView(f.screen.rootView.tableView, numberOfRowsInSection: 0), 0)
        XCTAssertFalse(try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem).isEnabled)
    }

    func testInitialSearchShowsEmptyStateAndHidesTable() throws {
        let f = try ValidatorSearchScreenFixture()
        XCTAssertTrue(f.screen.shouldDisplayEmptyState); XCTAssertTrue(f.screen.rootView.tableView.isHidden)
        XCTAssertTrue(f.screen.contentViewForEmptyState === f.screen.rootView.emptyStateContainer)
        XCTAssertNotNil(f.screen.viewForEmptyState); XCTAssertEqual(f.screen.verticalSpacingForEmptyState, 26)
    }

    func testPopulatedResultsRevealTableAndPreserveRowCount() throws {
        let f = try ValidatorSearchScreenFixture()
        f.bind([ValidatorSearchScreenFixture.cell(), ValidatorSearchScreenFixture.cell(name: "Validator B")])
        XCTAssertFalse(f.screen.shouldDisplayEmptyState); XCTAssertFalse(f.screen.rootView.tableView.isHidden)
        XCTAssertEqual(f.screen.tableView(f.screen.rootView.tableView, numberOfRowsInSection: 0), 2)
    }

    func testEmptyCompletedSearchKeepsResultsPlaceholder() throws {
        let f = try ValidatorSearchScreenFixture(); f.bind([])
        XCTAssertTrue(f.screen.shouldDisplayEmptyState); XCTAssertTrue(f.screen.rootView.tableView.isHidden)
        XCTAssertNotNil(f.screen.viewForEmptyState)
    }

    func testDoneEnabledOnlyWhileSelectionDiffersFromInitial() throws {
        let f = try ValidatorSearchScreenFixture(); let button = try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem)
        f.bind([ValidatorSearchScreenFixture.cell()], changed: true); XCTAssertTrue(button.isEnabled)
        f.bind([ValidatorSearchScreenFixture.cell()], changed: false); XCTAssertFalse(button.isEnabled)
    }

    func testDoneBarButtonDispatchesApplyThroughNativeTargetAction() throws {
        let f = try ValidatorSearchScreenFixture(); f.bind([ValidatorSearchScreenFixture.cell()], changed: true)
        let button = try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem)
        XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(button.action), to: button.target, from: button, for: nil))
        XCTAssertEqual(f.output.events, ["setup", "apply"])
    }

    func testResetDiscardsResultsAndDisablesDone() throws {
        let f = try ValidatorSearchScreenFixture(); f.bind([ValidatorSearchScreenFixture.cell()], changed: true)
        f.screen.didReset()
        XCTAssertEqual(f.screen.tableView(f.screen.rootView.tableView, numberOfRowsInSection: 0), 0)
        XCTAssertTrue(f.screen.rootView.tableView.isHidden); XCTAssertTrue(f.screen.shouldDisplayEmptyState)
        XCTAssertFalse(try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem).isEnabled)
    }

    func testSearchSpinnerStartsAndStopsWithoutChangingSelection() throws {
        let f = try ValidatorSearchScreenFixture(); f.bind([ValidatorSearchScreenFixture.cell()], changed: true)
        f.screen.didStartSearch()
        let spinner = try XCTUnwrap(f.screen.rootView.searchField.rightView as? UIActivityIndicatorView)
        XCTAssertTrue(spinner.isAnimating); XCTAssertEqual(f.screen.rootView.searchField.rightViewMode, .always)
        f.screen.didStopSearch()
        XCTAssertFalse(spinner.isAnimating); XCTAssertNil(f.screen.rootView.searchField.rightView)
        XCTAssertTrue(try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem).isEnabled)
    }

    func testRepeatedSearchStartReusesSpinnerAndStopIsIdempotent() throws {
        let f = try ValidatorSearchScreenFixture(); f.screen.didStopSearch(); f.screen.didStartSearch()
        let spinner = try XCTUnwrap(f.screen.rootView.searchField.rightView)
        f.screen.didStartSearch(); XCTAssertTrue(f.screen.rootView.searchField.rightView === spinner)
        f.screen.didStopSearch(); f.screen.didStopSearch(); XCTAssertNil(f.screen.rootView.searchField.rightView)
    }

    func testNamedValidatorCellBindsDetailsAndCurrentDelegate() throws {
        let f = try ValidatorSearchScreenFixture(); f.bind([ValidatorSearchScreenFixture.cell()])
        let cell = try XCTUnwrap(f.screen.tableView(f.screen.rootView.tableView, cellForRowAt: IndexPath(row: 0, section: 0)) as? CustomValidatorCell)
        XCTAssertEqual(cell.titleLabel.text, "Validator A"); XCTAssertEqual(cell.titleLabel.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(cell.detailsLabel.attributedText?.string, "12% reward")
        XCTAssertEqual(cell.detailsAuxLabel.text, "5 nominators"); XCTAssertTrue(cell.delegate === f.screen)
    }

    func testUnnamedValidatorCellUsesAddressWithMiddleTruncation() throws {
        let f = try ValidatorSearchScreenFixture(); f.bind([ValidatorSearchScreenFixture.cell(name: nil)])
        let cell = try XCTUnwrap(f.screen.tableView(f.screen.rootView.tableView, cellForRowAt: IndexPath(row: 0, section: 0)) as? CustomValidatorCell)
        XCTAssertEqual(cell.titleLabel.text, "synthetic-validator-address")
        XCTAssertEqual(cell.titleLabel.lineBreakMode, .byTruncatingMiddle)
    }

    func testCellRebindingClearsPriorWarningsAndErrors() {
        let cell = CustomValidatorCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: ValidatorSearchScreenFixture.cell(warning: true, error: true))
        XCTAssertEqual(cell.statusStackView.arrangedSubviews.count, 2)
        cell.bind(viewModel: ValidatorSearchScreenFixture.cell())
        XCTAssertTrue(cell.statusStackView.arrangedSubviews.isEmpty)
    }

    func testCellSelectionIconTracksLatestModel() {
        let cell = CustomValidatorCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: ValidatorSearchScreenFixture.cell(selected: true))
        XCTAssertEqual(cell.iconView.image, R.image.iconListSelectionOn())
        cell.bind(viewModel: ValidatorSearchScreenFixture.cell(selected: false))
        XCTAssertEqual(cell.iconView.image, R.image.iconListSelectionOff())
    }

    func testRowTapForwardsExactSelectionIndex() throws {
        let f = try ValidatorSearchScreenFixture()
        f.bind([ValidatorSearchScreenFixture.cell(), ValidatorSearchScreenFixture.cell(name: "B")])
        f.screen.tableView(f.screen.rootView.tableView, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(f.output.selections, [1]); XCTAssertTrue(f.output.info.isEmpty)
    }

    func testDetachedCellInfoDoesNotInventAnIndex() throws {
        let f = try ValidatorSearchScreenFixture()
        f.screen.didTapInfoButton(in: CustomValidatorCell(style: .default, reuseIdentifier: nil))
        XCTAssertTrue(f.output.info.isEmpty)
    }

    func testVisibleCellInfoButtonForwardsItsCurrentIndex() throws {
        let f = try ValidatorSearchScreenFixture()
        f.bind([ValidatorSearchScreenFixture.cell(), ValidatorSearchScreenFixture.cell(name: "B")])
        f.screen.view.layoutIfNeeded(); f.screen.rootView.tableView.layoutIfNeeded()
        let cell = try XCTUnwrap(f.screen.rootView.tableView.cellForRow(at: IndexPath(row: 1, section: 0)) as? CustomValidatorCell)
        cell.infoButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.info, [1]); XCTAssertTrue(f.output.selections.isEmpty)
    }

    func testReturnSearchesLiteralTextAndDoesNotInsertNewline() throws {
        let f = try ValidatorSearchScreenFixture(); let field = f.screen.rootView.searchField
        field.text = "  Alice  "
        XCTAssertFalse(f.screen.textFieldShouldReturn(field)); XCTAssertEqual(f.output.searches, ["  Alice  "])
    }

    func testClearSearchesEmptyQueryAndAllowsNativeClear() throws {
        let f = try ValidatorSearchScreenFixture()
        XCTAssertTrue(f.screen.textFieldShouldClear(f.screen.rootView.searchField))
        XCTAssertEqual(f.output.searches, [""])
    }

    func testEditingSearchUsesReplacementRangeInCurrentText() throws {
        let f = try ValidatorSearchScreenFixture(); let field = f.screen.rootView.searchField
        field.text = "Alice"
        XCTAssertTrue(f.screen.textField(field, shouldChangeCharactersIn: NSRange(location: 1, length: 3), replacementString: "nn"))
        XCTAssertEqual(f.output.searches, ["Anne"])
        XCTAssertEqual(field.text, "Alice", "The delegate leaves UIKit responsible for applying the edit")
    }

    func testEditingSearchHandlesUTF16EmojiRange() throws {
        let f = try ValidatorSearchScreenFixture(); let field = f.screen.rootView.searchField
        field.text = "A😀B"
        XCTAssertTrue(f.screen.textField(field, shouldChangeCharactersIn: NSRange(location: 1, length: 2), replacementString: "é"))
        XCTAssertEqual(f.output.searches, ["AéB"])
    }

    func testDeletingEntireQueryEmitsEmptySearch() throws {
        let f = try ValidatorSearchScreenFixture(); let field = f.screen.rootView.searchField; field.text = "Alice"
        XCTAssertTrue(f.screen.textField(field, shouldChangeCharactersIn: NSRange(location: 0, length: 5), replacementString: ""))
        XCTAssertEqual(f.output.searches, [""])
    }

    func testEnglishLocalizationLabelsNavigationAndSearch() throws {
        let f = try ValidatorSearchScreenFixture(); f.screen.applyLocalization()
        XCTAssertEqual(f.screen.title, "Search"); XCTAssertEqual(f.screen.navigationItem.rightBarButtonItem?.title, "Done")
        XCTAssertFalse(try XCTUnwrap(f.screen.rootView.searchField.placeholder).isEmpty)
    }
}
