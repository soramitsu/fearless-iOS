import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class AssetManagementScreenContractTests: XCTestCase {
    func testLoadingConnectsOutputAndTableExactlyOnce() throws {
        let f = try AssetManagementScreenFixture(); f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.events, ["load"])
        XCTAssertTrue(f.output.loadedView === f.screen)
        XCTAssertTrue(f.screen.rootView.tableView.delegate === f.screen)
        XCTAssertTrue(f.screen.rootView.tableView.dataSource === f.screen)
        XCTAssertEqual(f.screen.numberOfSections(in: f.screen.rootView.tableView), 0)
        XCTAssertTrue(f.screen.rootView.emptyResultsLabel.isHidden)
    }

    func testNativeDoneAndNetworkButtonsForwardOneActionEach() throws {
        let f = try AssetManagementScreenFixture()
        f.screen.rootView.doneButton.sendActions(for: .touchUpInside)
        f.screen.rootView.filterNetworksButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.events, ["load", "done", "networks"])
    }

    func testReturnForwardsCurrentSearchTextWithoutTrimming() throws {
        let f = try AssetManagementScreenFixture(); let search = f.screen.rootView.searchTextField
        search.textField.text = "  UNIT  "
        XCTAssertTrue(search.textFieldShouldReturn(search.textField))
        XCTAssertEqual(f.output.searches, ["  UNIT  "])
    }

    func testSearchClearForwardsEmptyValue() throws {
        let f = try AssetManagementScreenFixture(); let search = f.screen.rootView.searchTextField
        search.textField.text = ""; search.textFieldDidChange()
        XCTAssertEqual(f.output.searches, [""])
    }

    func testPullRefreshReachesOutputAndModelCompletionStopsSpinner() throws {
        let f = try AssetManagementScreenFixture()
        let refresh = try XCTUnwrap(f.screen.rootView.tableView.refreshControl)
        refresh.beginRefreshing(); refresh.sendActions(for: .valueChanged)
        XCTAssertEqual(f.output.events, ["load", "refresh"])
        f.bind([])
        XCTAssertFalse(refresh.isRefreshing)
    }

    func testEmptyResultShowsPlaceholderAndPopulatedResultRemovesIt() throws {
        let f = try AssetManagementScreenFixture(); f.bind([])
        XCTAssertFalse(f.screen.rootView.emptyResultsLabel.isHidden)
        XCTAssertNotNil(f.screen.rootView.emptyResultsLabel.superview)
        XCTAssertFalse(f.screen.rootView.emptyResultsLabel.text.or("").isEmpty)
        f.bind([AssetManagementScreenFixture.section()])
        XCTAssertTrue(f.screen.rootView.emptyResultsLabel.isHidden)
    }

    func testBindingUpdatesNetworkAccessibilityAndAddAssetVisibility() throws {
        let f = try AssetManagementScreenFixture(); f.bind([], filter: "Network A", addHidden: false)
        XCTAssertEqual(f.screen.rootView.filterNetworksButton.accessibilityValue, "Network A")
        XCTAssertFalse(f.screen.rootView.addAssetButton.isHidden)
        f.bind([], filter: "All networks", addHidden: true)
        XCTAssertEqual(f.screen.rootView.filterNetworksButton.accessibilityValue, "All networks")
        XCTAssertTrue(f.screen.rootView.addAssetButton.isHidden)
    }

    func testExpandedAndCollapsedGroupsHaveExpectedVisibleRows() throws {
        let f = try AssetManagementScreenFixture()
        f.bind([AssetManagementScreenFixture.section(), AssetManagementScreenFixture.section(expanded: false)])
        let table = f.screen.rootView.tableView
        XCTAssertEqual(f.screen.numberOfSections(in: table), 2)
        XCTAssertEqual(f.screen.tableView(table, numberOfRowsInSection: 0), 2)
        XCTAssertEqual(f.screen.tableView(table, numberOfRowsInSection: 1), 0)
    }

    func testUngroupedAssetsRemainVisibleRegardlessOfExpandedFlag() throws {
        let f = try AssetManagementScreenFixture()
        f.bind([AssetManagementScreenFixture.section(grouped: false, expanded: false)])
        XCTAssertEqual(f.screen.tableView(f.screen.rootView.tableView, numberOfRowsInSection: 0), 2)
    }

    func testMissingRowSectionReturnsZeroWithoutInventingCells() throws {
        let f = try AssetManagementScreenFixture(); f.bind([])
        XCTAssertEqual(f.screen.tableView(f.screen.rootView.tableView, numberOfRowsInSection: 0), 0)
        XCTAssertEqual(f.screen.tableView(f.screen.rootView.tableView, numberOfRowsInSection: -1), 0)
    }

    func testNativeCellDisplaysBalancesAndHiddenAssetState() throws {
        let f = try AssetManagementScreenFixture(); f.bind([AssetManagementScreenFixture.section()])
        let table = f.screen.rootView.tableView
        let cell = try XCTUnwrap(f.screen.tableView(table, cellForRowAt: IndexPath(row: 1, section: 0)) as? AssetManagementTableCell)
        XCTAssertEqual(cell.symbolLabel.text, "UNIT"); XCTAssertEqual(cell.chainNameLabel.text, "Test network")
        XCTAssertEqual(cell.balanceLabel.text, "17 UNIT"); XCTAssertEqual(cell.fiatBalanceLabel.text, "$34")
        XCTAssertFalse(cell.switchView.isOn); XCTAssertFalse(cell.balanceTextsContainer.isHidden)
    }

    func testSelectionBeforeAnyModelDoesNotReachOutput() throws {
        let f = try AssetManagementScreenFixture()
        f.screen.tableView(f.screen.rootView.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(f.output.selections.isEmpty)
    }

    func testSelectionUsesLatestCompleteModelAndExactRow() throws {
        let f = try AssetManagementScreenFixture(); let sections = [AssetManagementScreenFixture.section()]
        f.bind(sections, filter: "Old network"); f.bind(sections, filter: "New network")
        let index = IndexPath(row: 1, section: 0)
        f.screen.tableView(f.screen.rootView.tableView, didSelectRowAt: index)
        XCTAssertEqual(f.output.selections.count, 1)
        XCTAssertEqual(f.output.selections.first?.0, index)
        XCTAssertEqual(f.output.selections.first?.1.filterButtonTitle, "New network")
    }

    func testGroupHeaderShowsAssetNameCountAndExpandableHeight() throws {
        let f = try AssetManagementScreenFixture(); f.bind([AssetManagementScreenFixture.section()])
        let table = f.screen.rootView.tableView
        let header = try XCTUnwrap(f.screen.tableView(table, viewForHeaderInSection: 0) as? AssetManagementTableHeaderView)
        XCTAssertEqual(header.symbolLabel.text, "UNIT group"); XCTAssertEqual(header.countLabel.text, "2 assets")
        XCTAssertNotNil(header.imageView.image)
        XCTAssertEqual(f.screen.tableView(table, heightForHeaderInSection: 0), UITableView.automaticDimension)
    }

    func testUngroupedSectionHasNoVisibleHeaderOrFooter() throws {
        let f = try AssetManagementScreenFixture(); f.bind([AssetManagementScreenFixture.section(grouped: false)])
        let table = f.screen.rootView.tableView
        XCTAssertFalse(f.screen.tableView(table, viewForHeaderInSection: 0) is AssetManagementTableHeaderView)
        XCTAssertEqual(f.screen.tableView(table, heightForHeaderInSection: 0), .leastNormalMagnitude)
        XCTAssertEqual(f.screen.tableView(table, heightForFooterInSection: 0), .leastNormalMagnitude)
    }

    func testSectionReloadReplacesExpansionAndSelectionModel() throws {
        let f = try AssetManagementScreenFixture(); f.bind([AssetManagementScreenFixture.section()])
        f.screen.didReceive(viewModel: AssetManagementScreenFixture.model(
            [AssetManagementScreenFixture.section(expanded: false)], filter: "Updated"
        ), on: 0)
        XCTAssertEqual(f.screen.tableView(f.screen.rootView.tableView, numberOfRowsInSection: 0), 0)
        f.screen.tableView(f.screen.rootView.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(f.output.selections.first?.1.filterButtonTitle, "Updated")
    }

    func testDisplayedHeaderRegistersSingleTapForItsSection() throws {
        let f = try AssetManagementScreenFixture(); let header = UIView()
        f.screen.tableView(f.screen.rootView.tableView, willDisplayHeaderView: header, forSection: 3)
        let tap = try XCTUnwrap(header.gestureRecognizers?.first as? UITapGestureRecognizer)
        XCTAssertEqual(header.tag, 3); XCTAssertEqual(tap.numberOfTapsRequired, 1)
        XCTAssertEqual(tap.numberOfTouchesRequired, 1)
    }

    func testEnglishLocalizationLabelsActionsAndSearchAccessibly() throws {
        let f = try AssetManagementScreenFixture(); f.screen.applyLocalization()
        XCTAssertEqual(f.screen.rootView.doneButton.title(for: .normal), "Done")
        XCTAssertEqual(f.screen.rootView.searchTextField.textField.placeholder, "Search")
        XCTAssertEqual(f.screen.rootView.searchTextField.textField.accessibilityLabel, "Search")
        XCTAssertEqual(f.screen.rootView.tableView.accessibilityLabel, f.screen.rootView.manageAssetStubLabel.text)
    }

    func testDetachedRootActionsDoNotRetainController() throws {
        let output = AssetManagementScreenOutput()
        var screen: AssetManagementViewController? = AssetManagementViewController(output: output, localizationManager: nil)
        screen?.loadViewIfNeeded(); let root = try XCTUnwrap(screen?.rootView); weak var weakScreen = screen
        screen = nil; XCTAssertNil(weakScreen)
        root.doneButton.sendActions(for: .touchUpInside)
        root.filterNetworksButton.sendActions(for: .touchUpInside)
        root.searchTextField.onTextDidChanged?("late")
        XCTAssertEqual(output.events, ["load"]); XCTAssertTrue(output.searches.isEmpty)
    }

    func testCellRebindKeepsBalancesInspectableAsVisibilityChanges() {
        let cell = AssetManagementTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: AssetManagementScreenFixture.cell(hidden: true, grouped: true))
        XCTAssertFalse(cell.switchView.isOn); XCTAssertFalse(cell.balanceTextsContainer.isHidden)
        cell.bind(viewModel: AssetManagementScreenFixture.cell())
        XCTAssertTrue(cell.switchView.isOn); XCTAssertFalse(cell.balanceTextsContainer.isHidden)
        XCTAssertEqual(cell.symbolLabel.textColor, R.color.colorWhite())
        XCTAssertEqual(cell.contentView.backgroundColor, R.color.colorBlack19())
    }

    func testLoadingCellRestoresBalancesWhenLoadingCompletes() {
        let cell = AssetManagementTableCell(style: .default, reuseIdentifier: nil)
        cell.frame = CGRect(x: 0, y: 0, width: 390, height: 80); cell.layoutIfNeeded()
        cell.bind(viewModel: AssetManagementScreenFixture.cell(loading: true))
        XCTAssertEqual(cell.balanceLabel.alpha, 0); XCTAssertEqual(cell.fiatBalanceLabel.alpha, 0)
        cell.bind(viewModel: AssetManagementScreenFixture.cell(loading: true))
        cell.bind(viewModel: AssetManagementScreenFixture.cell())
        XCTAssertEqual(cell.balanceLabel.alpha, 1); XCTAssertEqual(cell.fiatBalanceLabel.alpha, 1)
    }

    func testCellReuseCancelsExactImageTargetAndClearsImages() {
        let image = NftCellImageProbe(); let cell = AssetManagementTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: AssetManagementScreenFixture.cell(image: image))
        XCTAssertEqual(image.loads.count, 1); XCTAssertEqual(image.loads.first?.size, CGSize(width: 32, height: 32))
        XCTAssertEqual(image.loads.first?.radius, 16)
        cell.iconImageView.image = UIImage(); cell.iconImageView.highlightedImage = UIImage()
        cell.prepareForReuse(); cell.prepareForReuse()
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(cell.iconImageView)])
        XCTAssertNil(cell.iconImageView.image); XCTAssertNil(cell.iconImageView.highlightedImage)
    }

    func testHeaderReuseCancelsExactImageTargetAndClearsModel() {
        let image = NftCellImageProbe(); let header = AssetManagementTableHeaderView(reuseIdentifier: nil)
        header.bind(viewModel: AssetManagementScreenFixture.section(image: image))
        XCTAssertEqual(image.loads.count, 1)
        header.assetImageView.image = UIImage(); header.assetImageView.highlightedImage = UIImage()
        header.prepareForReuse(); header.prepareForReuse()
        XCTAssertEqual(image.cancelledTargets, [ObjectIdentifier(header.assetImageView)])
        XCTAssertNil(header.assetImageView.image); XCTAssertNil(header.assetImageView.highlightedImage)
        XCTAssertNil(header.viewModel)
    }
}
