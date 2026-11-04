import SoraUI
import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class CrowdloanScreenContractTests: XCTestCase {
    func testLoadingViewStartsPresenterOnce() throws {
        let f = try CrowdloanScreenFixture(); f.controller.loadViewIfNeeded()
        XCTAssertEqual(f.output.setups, 1); XCTAssertFalse(f.controller.navigationItem.title?.isEmpty ?? true)
    }

    func testNoChainHasNoVisibleSections() throws {
        let f = try CrowdloanScreenFixture(chain: false); XCTAssertEqual(f.table.numberOfSections, 0)
    }

    func testLoadingChainShowsIdentityAndWikiRows() throws {
        let f = try CrowdloanScreenFixture(); XCTAssertEqual(f.table.numberOfSections, 1); XCTAssertEqual(f.table.numberOfRows(inSection: 0), 2)
        XCTAssertTrue(try f.cell(0, 0) is CrowdloanChainTableViewCell); XCTAssertTrue(try f.cell(0, 1) is CrowdloanWikiTableViewCell)
    }

    func testBothFundCategoriesHaveSeparateVisibleSections() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded()
        XCTAssertEqual(f.table.numberOfSections, 3); XCTAssertEqual(f.table.numberOfRows(inSection: 1), 1); XCTAssertEqual(f.table.numberOfRows(inSection: 2), 1)
        XCTAssertTrue(try f.cell(1, 0) is ActiveCrowdloanTableViewCell); XCTAssertTrue(try f.cell(2, 0) is CompletedCrowdloanTableViewCell)
    }

    func testActiveOnlySectionUsesActiveCells() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded(completed: false)
        XCTAssertEqual(f.table.numberOfSections, 2); XCTAssertTrue(try f.cell(1, 0) is ActiveCrowdloanTableViewCell)
    }

    func testCompletedOnlySectionUsesCompletedCells() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded(active: false)
        XCTAssertEqual(f.table.numberOfSections, 2); XCTAssertTrue(try f.cell(1, 0) is CompletedCrowdloanTableViewCell)
    }

    func testLoadedWithoutFundSectionsKeepsChainAndWiki() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded(active: false, completed: false)
        XCTAssertEqual(f.table.numberOfSections, 1); XCTAssertEqual(f.table.numberOfRows(inSection: 0), 2); XCTAssertFalse(f.controller.shouldDisplayEmptyState)
    }

    func testActiveSelectionRoutesExactParaId() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded()
        f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: 0, section: 1)); XCTAssertEqual(f.output.selections, [1])
    }

    func testCompletedSelectionDoesNotOpenContribution() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded()
        f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: 0, section: 2)); XCTAssertTrue(f.output.selections.isEmpty)
    }

    func testCompletedOnlySelectionDoesNotOpenContribution() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded(active: false)
        f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: 0, section: 1)); XCTAssertTrue(f.output.selections.isEmpty)
    }

    func testLoadingSelectionDoesNotRouteStaleFund() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded(); f.controller.didReceive(listState: .loading)
        f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: 0, section: 1)); XCTAssertTrue(f.output.selections.isEmpty)
    }

    func testChainButtonDispatchesSelectionOnceAfterRebinding() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded(); try f.loaded()
        let cell = try XCTUnwrap(f.cell(0, 0) as? CrowdloanChainTableViewCell)
        cell.chainSelectionView.sendActions(for: .touchUpInside); XCTAssertEqual(f.output.chains, 1)
    }

    func testWikiButtonDispatchesConfiguredActionOnce() throws {
        let f = try CrowdloanScreenFixture(); let cell = try XCTUnwrap(f.cell(0, 1) as? CrowdloanWikiTableViewCell)
        cell.wikiCrowdloansView.sendActions(for: .touchUpInside); XCTAssertEqual(f.output.wiki, 1)
    }

    func testFirstAppearanceSubscribesWithoutRefreshingAgain() throws {
        let f = try CrowdloanScreenFixture(); f.controller.viewDidAppear(false)
        XCTAssertEqual(f.output.online, 1); XCTAssertTrue(f.output.refreshes.isEmpty)
    }

    func testReappearanceRefreshesAndRestoresSubscriptions() throws {
        let f = try CrowdloanScreenFixture(); f.controller.viewDidAppear(false); f.controller.viewDidDisappear(false); f.controller.viewDidAppear(false)
        XCTAssertEqual(f.output.online, 2); XCTAssertEqual(f.output.offline, 1); XCTAssertEqual(f.output.refreshes, [true])
    }

    func testPullToRefreshRequestsResetAndEndsSpinner() throws {
        let f = try CrowdloanScreenFixture(); f.table.refreshControl?.beginRefreshing(); f.controller.actionRefresh()
        XCTAssertEqual(f.output.refreshes, [true]); XCTAssertEqual(f.table.refreshControl?.isRefreshing, false)
    }

    func testEmptyStateShowsMessageAndKeepsChainRows() throws {
        let f = try CrowdloanScreenFixture(); f.controller.didReceive(listState: .empty)
        XCTAssertTrue(f.controller.shouldDisplayEmptyState); XCTAssertTrue(f.controller.viewForEmptyState is EmptyStateView)
        XCTAssertTrue(f.table.tableFooterView === f.controller.rootView.statusView); XCTAssertEqual(f.table.numberOfSections, 1)
    }

    func testErrorStatePreservesExactMessageAndRetryAction() throws {
        let f = try CrowdloanScreenFixture(); f.controller.didReceive(listState: .error(message: "Offline test"))
        let error = try XCTUnwrap(f.controller.viewForEmptyState as? ErrorStateView); XCTAssertEqual(error.errorDescriptionLabel.text, "Offline test")
        f.controller.didRetry(errorView: error); XCTAssertEqual(f.output.refreshes, [true]); XCTAssertTrue(f.controller.shouldDisplayEmptyState)
    }

    func testLoadedStateClearsOldErrorFooter() throws {
        let f = try CrowdloanScreenFixture(); f.controller.didReceive(listState: .error(message: "Offline")); try f.loaded()
        XCTAssertFalse(f.controller.shouldDisplayEmptyState); XCTAssertNil(f.controller.viewForEmptyState); XCTAssertNil(f.table.tableFooterView)
    }

    func testLoadingStateClearsOldEmptyFooter() throws {
        let f = try CrowdloanScreenFixture(); f.controller.didReceive(listState: .empty); f.controller.didReceive(listState: .loading)
        XCTAssertFalse(f.controller.shouldDisplayEmptyState); XCTAssertNil(f.controller.viewForEmptyState); XCTAssertNil(f.table.tableFooterView)
    }

    func testFundHeadersArePresentOnlyForFundSections() throws {
        let f = try CrowdloanScreenFixture(); try f.loaded()
        XCTAssertNil(f.controller.tableView(f.table, viewForHeaderInSection: 0))
        XCTAssertTrue(f.controller.tableView(f.table, viewForHeaderInSection: 1) is CrowdloanStatusSectionView)
        XCTAssertTrue(f.controller.tableView(f.table, viewForHeaderInSection: 2) is CrowdloanStatusSectionView)
        XCTAssertEqual(f.controller.tableView(f.table, heightForHeaderInSection: 0), 0)
        XCTAssertEqual(f.controller.tableView(f.table, heightForHeaderInSection: 1), 40)
    }

    func testLocalizationBeforeLoadingDoesNotForceViewCreation() throws {
        let output = CrowdloanScreenPresenter()
        let controller = try CrowdloanListViewController(presenter: output, localizationManager: XCTUnwrap(SoraFoundation.LocalizationManager(localization: "en")))
        controller.applyLocalization(); XCTAssertFalse(controller.isViewLoaded); XCTAssertEqual(output.setups, 0)
    }
}
