@testable import fearless
import Foundation
import SoraFoundation
import UIKit
import XCTest

@MainActor
final class NetworkIssueScreenTests: XCTestCase {
    func testActualScreenConnectsOutputAndNativeTableDelegates() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        XCTAssertEqual(f.output.loads, 1)
        XCTAssertTrue(f.output.loadedView === f.screen)
        XCTAssertTrue(f.screen.rootView.tableView.delegate === f.screen)
        XCTAssertTrue(f.screen.rootView.tableView.dataSource === f.screen)
        XCTAssertFalse(f.screen.rootView.tableView.allowsSelection)
    }

    func testBothVisibleCloseControlsDeliverExactlyOneDismissEach() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        f.screen.rootView.closeButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.closes, 1)
        f.screen.rootView.bottomCloseButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.closes, 2)
        XCTAssertTrue(f.output.selected.isEmpty)
    }

    func testReceivingAndClearingRowsUpdatesNativeDataSourceAndEmptyState() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        XCTAssertTrue(f.screen.shouldDisplayEmptyState)
        f.load([f.network("a"), f.missing("b")])
        XCTAssertEqual(f.screen.rootView.tableView.numberOfRows(inSection: 0), 2)
        XCTAssertFalse(f.screen.shouldDisplayEmptyState)
        f.load([])
        XCTAssertEqual(f.screen.rootView.tableView.numberOfRows(inSection: 0), 0)
        XCTAssertTrue(f.screen.shouldDisplayEmptyState)
    }

    func testSingleEndpointCellBindsActualLabelsAndResolveButton() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        let model = f.network("sole")
        f.load([model])
        let cell = try f.cell()
        let labels = networkIssueDescendants(cell, as: UILabel.self).compactMap { $0.text }
        XCTAssertTrue(labels.contains(model.chainNameTitle))
        XCTAssertTrue(labels.contains(model.issueDescription))
        let button = try f.button(cell)
        XCTAssertEqual(button.imageWithTitleView?.title, R.string.localizable.commonResolve(preferredLanguages: ["en"]))
        XCTAssertEqual(button.triangularedView?.fillColor, R.color.colorPink())
    }

    func testMultipleEndpointCellOffersSwitchActionOnItsMountedRow() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        f.load([f.network("first"), f.network("second", nodes: 2)])
        let cell = try f.cell(1)
        let button = try f.button(cell)
        XCTAssertEqual(button.imageWithTitleView?.title, R.string.localizable.switchNode(preferredLanguages: ["en"]))
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.selected, [IndexPath(row: 1, section: 0)])
    }

    func testMissingAccountCellUsesAccountActionAndOrangeStyle() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        f.load([f.missing("a")])
        let button = try f.button(f.cell())
        XCTAssertEqual(button.imageWithTitleView?.title, R.string.localizable.accountsAddAccount(preferredLanguages: ["en"]))
        XCTAssertEqual(button.triangularedView?.fillColor, R.color.colorOrange())
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.selected, [IndexPath(row: 0, section: 0)])
    }

    func testRebindingReusedCellReplacesLabelsStyleAndDoesNotDuplicateCallbacks() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        let oldModel = f.network("old", nodes: 2)
        f.load([oldModel])
        let cell = try f.cell()
        cell.prepareForReuse()
        let replacement = f.missing("new")
        cell.bind(viewModel: replacement)
        cell.bind(viewModel: replacement)
        let labels = networkIssueDescendants(cell, as: UILabel.self).compactMap { $0.text }
        XCTAssertTrue(labels.contains(replacement.chainNameTitle))
        XCTAssertFalse(labels.contains(oldModel.chainNameTitle))
        let button = try f.button(cell)
        XCTAssertEqual(button.triangularedView?.fillColor, R.color.colorOrange())
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.selected, [IndexPath(row: 0, section: 0)])
    }

    func testInvalidCellKindIsIgnoredByWillDisplayWithoutRouting() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        f.screen.tableView(f.screen.rootView.tableView, willDisplay: UITableViewCell(), forRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(f.output.selected.isEmpty)
        XCTAssertTrue(f.screen.shouldDisplayEmptyState)
    }

    func testEmptyStateIsInformationalAndCannotTriggerRetry() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        let empty = try XCTUnwrap(f.screen.viewForEmptyState as? ErrorStateView)
        XCTAssertEqual(empty.errorDescriptionLabel.text, R.string.localizable.networkIssuesEmptyStateTitle(preferredLanguages: ["en"]))
        XCTAssertTrue(empty.retryButton.isHidden)
        XCTAssertTrue(empty.iconImageView.isHidden)
        XCTAssertFalse(empty.isUserInteractionEnabled)
        XCTAssertTrue(f.screen.contentViewForEmptyState === f.screen.rootView)
    }

    func testLocalizationUpdatesVisibleHeaderAndCloseTitle() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        f.screen.applyLocalization()
        XCTAssertEqual(f.screen.rootView.titleLabel.text, R.string.localizable.networkIssueStub(preferredLanguages: ["en"]))
        XCTAssertEqual(f.screen.rootView.bottomCloseButton.imageWithTitleView?.title, R.string.localizable.commonClose(preferredLanguages: ["en"]))
    }

    func testNilRowFromDetachedCellIsForwardedWithoutInventingAnIndex() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        let cell = NetworkIssuesNotificationTableCell(style: .default, reuseIdentifier: "detached")
        cell.delegate = f.screen
        cell.bind(viewModel: f.network("a"))
        try f.button(cell).sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.selected.count, 1)
        XCTAssertNil(f.output.selected[0])
    }

    func testActualWindowLayoutKeepsCloseActionsAndRowsWithinScreenWidth() throws {
        let f = try NetworkIssueScreenFixture(); defer { f.close() }
        f.load([f.network("a")])
        let root = f.screen.rootView
        XCTAssertGreaterThan(root.tableView.bounds.width, 0)
        XCTAssertGreaterThan(root.tableView.bounds.height, 0)
        XCTAssertGreaterThan(root.bottomCloseButton.bounds.height, 0)
        XCTAssertGreaterThan(root.closeButton.bounds.width, 0)
        XCTAssertGreaterThanOrEqual(root.tableView.frame.minX, 0)
        XCTAssertLessThanOrEqual(root.tableView.frame.maxX, root.bounds.width)
        XCTAssertLessThanOrEqual(root.bottomCloseButton.frame.maxY, root.bounds.height)
    }
}

@MainActor
private final class NetworkIssueScreenFixture {
    let output = NetworkIssueScreenOutputProbe()
    let screen: NetworkIssuesNotificationViewController
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    init() throws {
        screen = try NetworkIssuesNotificationViewController(output: output, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        window.rootViewController = screen
        window.isHidden = false
        screen.loadViewIfNeeded()
        window.layoutIfNeeded()
        screen.view.layoutIfNeeded()
    }

    func close() {
        window.isHidden = true; window.rootViewController = nil
    }

    func load(_ rows: [NetworkIssuesNotificationCellViewModel]) {
        screen.didReceive(viewModel: rows)
        screen.view.setNeedsLayout()
        screen.view.layoutIfNeeded()
        screen.rootView.tableView.layoutIfNeeded()
    }

    func network(_ id: String, nodes: Int = 1) -> NetworkIssuesNotificationCellViewModel {
        NetworkIssuesNotificationViewModelFactory().buildViewModel(for: [.network(chains: [NetworkIssueContractFixture.chain(id, nodes: nodes)])], locale: Locale(identifier: "en"), chainSettings: [])[0]
    }

    func missing(_ id: String) -> NetworkIssuesNotificationCellViewModel {
        NetworkIssuesNotificationViewModelFactory().buildViewModel(for: [.missingAccount(chains: [NetworkIssueContractFixture.chain(id)])], locale: Locale(identifier: "en"), chainSettings: [])[0]
    }

    func cell(_ index: Int = 0) throws -> NetworkIssuesNotificationTableCell {
        try XCTUnwrap(screen.rootView.tableView.cellForRow(at: IndexPath(row: index, section: 0)) as? NetworkIssuesNotificationTableCell)
    }

    func button(_ cell: NetworkIssuesNotificationTableCell) throws -> TriangularedButton {
        let controls = networkIssueDescendants(cell, as: TriangularedButton.self)
        XCTAssertEqual(controls.count, 1)
        return try XCTUnwrap(controls.first)
    }
}
