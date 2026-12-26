@testable import fearless
import Foundation
import SoraFoundation
import SSFModels
import UIKit
import XCTest

@MainActor
final class AssetNetworkScreenFixture {
    let output = AssetNetworkScreenOutput()
    let controller: AssetNetworksViewController
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    init() throws {
        controller = try AssetNetworksViewController(output: output, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        window.rootViewController = controller
        window.isHidden = false
        controller.loadViewIfNeeded()
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
    }

    func show(_ rows: [AssetNetworksTableCellModel]) {
        controller.didReceive(viewModels: rows)
        controller.view.layoutIfNeeded()
        controller.rootView.tableView.layoutIfNeeded()
    }

    func cell(_ row: Int = 0) throws -> AssetNetworksTableCell {
        try XCTUnwrap(controller.rootView.tableView.cellForRow(at: IndexPath(row: row, section: 0)) as? AssetNetworksTableCell)
    }

    func close() {
        window.isHidden = true; window.rootViewController = nil
    }

    static func row(_ name: String, issue: Bool = false) -> AssetNetworksTableCellModel {
        AssetNetworksTableCellModel(iconViewModel: nil, chainNameLabelText: name, cryptoBalanceLabelText: "2.75 DOT",
                                    fiatBalanceLabelText: "$5.50", chainAsset: AssetNetworkContractData.asset(name), hasIssues: issue)
    }
}

final class AssetNetworkScreenOutput: AssetNetworksViewOutput {
    weak var loadedView: AssetNetworksViewInput?
    var loads = 0
    var selected: [ChainAsset] = []
    var switcher: [Int] = []
    var sorts = 0
    var warnings: [ChainAsset] = []
    func didLoad(view: AssetNetworksViewInput) {
        loadedView = view; loads += 1
    }

    func didSelect(chainAsset: ChainAsset) {
        selected.append(chainAsset)
    }

    func didChangeNetworkSwitcher(segmentIndex: Int) {
        switcher.append(segmentIndex)
    }

    func didTapSortButton() {
        sorts += 1
    }

    func didTapResolveIssue(for chainAsset: ChainAsset) {
        warnings.append(chainAsset)
    }
}

@MainActor
final class AssetNetworkScreenTests: XCTestCase {
    func testActualScreenConnectsNativeTableAndExactOutputOnce() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        XCTAssertEqual(f.output.loads, 1)
        XCTAssertTrue(f.output.loadedView === f.controller)
        XCTAssertTrue(f.controller.rootView.tableView.delegate === f.controller)
        XCTAssertTrue(f.controller.rootView.tableView.dataSource === f.controller)
        f.controller.loadViewIfNeeded()
        XCTAssertEqual(f.output.loads, 1)
    }

    func testReceivingClearingAndReplacingRowsUpdatesActualDataSource() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.show([AssetNetworkScreenFixture.row("A"), AssetNetworkScreenFixture.row("B")])
        XCTAssertEqual(f.controller.rootView.tableView.numberOfRows(inSection: 0), 2)
        XCTAssertEqual(try f.cell(1).chainNameLabel.text, "B")
        f.show([])
        XCTAssertEqual(f.controller.rootView.tableView.numberOfRows(inSection: 0), 0)
        f.show([AssetNetworkScreenFixture.row("Current")])
        XCTAssertEqual(f.controller.rootView.tableView.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(try f.cell().chainNameLabel.text, "Current")
    }

    func testHealthyCellDisplaysExactBalanceLabelsAndHidesWarning() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.show([AssetNetworkScreenFixture.row("Polkadot")])
        let cell = try f.cell()
        XCTAssertEqual(cell.chainNameLabel.text, "Polkadot")
        XCTAssertEqual(cell.cryptoBalanceLabel.text, "2.75 DOT")
        XCTAssertEqual(cell.fiatBalanceLabel.text, "$5.50")
        XCTAssertFalse(cell.cryptoBalanceLabel.isHidden)
        XCTAssertFalse(cell.fiatBalanceLabel.isHidden)
        XCTAssertTrue(cell.warningButton.isHidden)
        XCTAssertEqual(cell.selectionStyle, .none)
    }

    func testIssueCellShowsWarningAndHidesPotentiallyMisleadingBalances() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.show([AssetNetworkScreenFixture.row("Unavailable", issue: true)])
        let cell = try f.cell()
        XCTAssertFalse(cell.warningButton.isHidden)
        XCTAssertTrue(cell.cryptoBalanceLabel.isHidden)
        XCTAssertTrue(cell.fiatBalanceLabel.isHidden)
        XCTAssertNotNil(cell.warningButton.image(for: .normal))
    }

    func testSelectingSecondNativeTableRowRoutesItsExactAsset() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        let rows = [AssetNetworkScreenFixture.row("A"), AssetNetworkScreenFixture.row("B")]
        f.show(rows)
        let table = f.controller.rootView.tableView
        table.delegate?.tableView?(table, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(f.output.selected.map(\.chain.chainId), [rows[1].chainAsset.chain.chainId])
    }

    func testOutOfRangeSelectionCannotRouteAnInventedNetwork() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.show([AssetNetworkScreenFixture.row("A")])
        let table = f.controller.rootView.tableView
        table.delegate?.tableView?(table, didSelectRowAt: IndexPath(row: 1, section: 0))
        table.delegate?.tableView?(table, didSelectRowAt: IndexPath(row: -1, section: 0))
        XCTAssertTrue(f.output.selected.isEmpty)
    }

    func testVisibleWarningButtonRoutesExactBoundNetworkOnce() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        let row = AssetNetworkScreenFixture.row("B", issue: true)
        f.show([row])
        try f.cell().warningButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.warnings.map(\.chain.chainId), [row.chainAsset.chain.chainId])
        XCTAssertTrue(f.output.selected.isEmpty)
    }

    func testRebindingCellReplacesWarningTargetWithoutDuplicatingActions() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        let old = AssetNetworkScreenFixture.row("Old", issue: true), current = AssetNetworkScreenFixture.row("Current", issue: true)
        f.show([old])
        let cell = try f.cell()
        cell.bind(viewModel: current)
        cell.bind(viewModel: current)
        cell.warningButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(cell.chainNameLabel.text, "Current")
        XCTAssertEqual(f.output.warnings.map(\.chain.chainId), [current.chainAsset.chain.chainId])
    }

    func testPreparingCellForReuseDisconnectsOldWarningAction() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.show([AssetNetworkScreenFixture.row("Old", issue: true)])
        let cell = try f.cell()
        cell.prepareForReuse()
        cell.warningButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(f.output.warnings.isEmpty)
        let current = AssetNetworkScreenFixture.row("Current", issue: true)
        cell.bind(viewModel: current)
        cell.warningButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.warnings.map(\.chain.chainId), [current.chainAsset.chain.chainId])
    }

    func testResolvingWarningRestoresBothBalanceLabels() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.show([AssetNetworkScreenFixture.row("A", issue: true)])
        let cell = try f.cell()
        cell.bind(viewModel: AssetNetworkScreenFixture.row("A"))
        XCTAssertTrue(cell.warningButton.isHidden)
        XCTAssertFalse(cell.cryptoBalanceLabel.isHidden)
        XCTAssertFalse(cell.fiatBalanceLabel.isHidden)
    }

    func testNativeSortButtonDeliversOneActionForEachTap() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.controller.rootView.sortButton.sendActions(for: .touchUpInside)
        f.controller.rootView.sortButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.sorts, 2)
        XCTAssertTrue(f.output.selected.isEmpty)
    }

    func testNetworkSwitcherForwardsBothActualSegmentChoices() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.controller.rootView.networkSwitcher.delegate?.didSelect(1)
        f.controller.rootView.networkSwitcher.delegate?.didSelect(0)
        XCTAssertEqual(f.output.switcher, [1, 0])
    }

    func testLayoutLocaleUpdatesBothVisibleSegmentTitles() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.controller.rootView.locale = Locale(identifier: "ja")
        f.controller.view.layoutIfNeeded()
        f.controller.rootView.networkSwitcher.layoutIfNeeded()
        let labels = labels(in: f.controller.rootView.networkSwitcher).compactMap(\.text)
        XCTAssertTrue(labels.contains(R.string.localizable.commonAvailableNetworks(preferredLanguages: ["ja"])))
        XCTAssertTrue(labels.contains(R.string.localizable.commonMyNetworks(preferredLanguages: ["ja"])))
    }

    func testControllerLocalizationUpdatesVisibleNetworkChoices() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.controller.rootView.locale = Locale(identifier: "en")
        f.controller.view.layoutIfNeeded()
        f.controller.rootView.networkSwitcher.layoutIfNeeded()
        let initialTexts = labels(in: f.controller.rootView.networkSwitcher).compactMap(\.text)
        XCTAssertTrue(initialTexts.contains(R.string.localizable.commonAvailableNetworks(preferredLanguages: ["en"])))
        XCTAssertTrue(initialTexts.contains(R.string.localizable.commonMyNetworks(preferredLanguages: ["en"])))
        f.controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "ja"))
        f.controller.applyLocalization()
        f.controller.view.layoutIfNeeded()
        f.controller.rootView.networkSwitcher.layoutIfNeeded()
        let texts = labels(in: f.controller.rootView.networkSwitcher).compactMap(\.text)
        XCTAssertTrue(texts.contains(R.string.localizable.commonAvailableNetworks(preferredLanguages: ["ja"])))
        XCTAssertTrue(texts.contains(R.string.localizable.commonMyNetworks(preferredLanguages: ["ja"])))
    }

    func testMountedLayoutKeepsControlsAndRowsInsideScreenWidth() throws {
        let f = try AssetNetworkScreenFixture(); defer { f.close() }
        f.show([AssetNetworkScreenFixture.row("A")])
        let root = f.controller.rootView
        for view in [root.networkSwitcher, root.sortButton, root.tableView] {
            XCTAssertGreaterThan(view.bounds.width, 0)
            XCTAssertGreaterThan(view.bounds.height, 0)
            XCTAssertGreaterThanOrEqual(view.frame.minX, 0)
            XCTAssertLessThanOrEqual(view.frame.maxX, root.bounds.width)
        }
        XCTAssertEqual(root.tableView.delegate?.tableView?(root.tableView, heightForRowAt: IndexPath(row: 0, section: 0)), 80)
        XCTAssertGreaterThan(try f.cell().bounds.width, 0)
    }

    private func labels(in view: UIView) -> [UILabel] {
        (view as? UILabel).map { [$0] } ?? view.subviews.flatMap { labels(in: $0) }
    }
}
