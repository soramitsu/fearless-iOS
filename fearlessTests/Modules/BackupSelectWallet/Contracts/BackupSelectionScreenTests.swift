import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BackupSelectionScreenTests: XCTestCase {
    func screen() throws -> (BackupSelectWalletViewController, BackupSelectionScreenOutput) {
        let output = BackupSelectionScreenOutput()
        let view = try BackupSelectWalletViewController(output: output, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        view.loadViewIfNeeded()
        view.view.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        view.view.layoutIfNeeded()
        return (view, output)
    }

    func labels(in view: UIView) -> [UILabel] {
        (view as? UILabel).map { [$0] } ?? view.subviews.flatMap { labels(in: $0) }
    }

    func testNativeTableRowsDisplayExactCurrentNames() throws {
        let (view, _) = try screen()
        let names = ["First synthetic", "Second synthetic"]
        view.didReceive(viewModels: names)
        let table = view.rootView.tableView
        XCTAssertEqual(view.tableView(table, numberOfRowsInSection: 0), 2)
        for (row, name) in names.enumerated() {
            let index = IndexPath(row: row, section: 0)
            let cell = view.tableView(table, cellForRowAt: index)
            XCTAssertTrue(cell is BackupSelectWalletTableCell)
            view.tableView(table, willDisplay: cell, forRowAt: index)
            XCTAssertEqual(labels(in: cell).compactMap(\.text), [name])
        }
    }

    func testNativeSelectionForwardsExactRowWithoutCreatingWallet() throws {
        let (view, output) = try screen()
        view.didReceive(viewModels: ["First", "Second"])
        let index = IndexPath(row: 1, section: 0)
        view.tableView(view.rootView.tableView, didSelectRowAt: index)
        XCTAssertEqual(output.selections, [index])
        XCTAssertEqual(output.creates, 0)
    }

    func testNativeBackAndCreateButtonsRouteOnce() throws {
        let (view, output) = try screen()
        view.loadViewIfNeeded()
        view.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        view.rootView.createButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.loads, 1)
        XCTAssertEqual(output.backs, 1)
        XCTAssertEqual(output.creates, 1)
    }

    func testEmptyStateTracksReplacementResults() throws {
        let (view, _) = try screen()
        view.didReceive(viewModels: [])
        XCTAssertTrue(view.shouldDisplayEmptyState)
        XCTAssertTrue(view.contentViewForEmptyState === view.rootView.container)
        XCTAssertNotNil(view.viewForEmptyState)
        view.didReceive(viewModels: ["Fetched"])
        XCTAssertFalse(view.shouldDisplayEmptyState)
        XCTAssertEqual(view.tableView(view.rootView.tableView, numberOfRowsInSection: 0), 1)
        view.didReceive(viewModels: [])
        XCTAssertTrue(view.shouldDisplayEmptyState)
    }

    func testCellRebindingClearsThePreviousWalletName() {
        let cell = BackupSelectWalletTableCell(style: .default, reuseIdentifier: "synthetic")
        cell.bind(name: "Old wallet")
        XCTAssertEqual(labels(in: cell).compactMap(\.text), ["Old wallet"])
        cell.bind(name: "Current wallet")
        XCTAssertEqual(labels(in: cell).compactMap(\.text), ["Current wallet"])
        cell.bind(name: nil)
        XCTAssertTrue(labels(in: cell).compactMap(\.text).isEmpty)
    }

    func testTemporaryDisappearanceDoesNotDisconnectAndLocalizationUpdatesButton() throws {
        let (view, output) = try screen()
        view.viewDidAppear(false)
        view.viewDidDisappear(false)
        XCTAssertEqual(output.appearances, 1)
        XCTAssertEqual(output.dismissals, 0)
        view.applyLocalization()
        XCTAssertEqual(view.rootView.createButton.imageWithTitleView?.title, R.string.localizable.backupSelectWalletCreateButton(preferredLanguages: ["en"]))
    }
}
