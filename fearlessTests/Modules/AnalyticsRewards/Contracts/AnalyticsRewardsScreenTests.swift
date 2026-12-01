import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class AnalyticsRewardsScreenTests: XCTestCase {
    var fixture: AnalyticsRewardsPresentationFixture!
    var controller: AnalyticsRewardsViewController!
    var window: UIWindow!

    override func setUpWithError() throws {
        fixture = try AnalyticsRewardsPresentationFixture()
        controller = try AnalyticsRewardsViewController(presenter: fixture.presenter, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        fixture.presenter.view = controller
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller; window.makeKeyAndVisible()
        controller.loadViewIfNeeded(); window.layoutIfNeeded()
    }

    override func tearDown() {
        fixture.detach(); window.isHidden = true; window.rootViewController = nil
        controller = nil; window = nil; fixture = nil
        super.tearDown()
    }

    func receiveRewards() {
        fixture.data.receive([fixture.data.reward("visible-reward", amount: 125)])
        window.layoutIfNeeded(); controller.rootView.tableView.layoutIfNeeded()
    }

    func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap(descendants)
    }

    func testMountedScreenSetsUpOnceAndShowsLoadingWithoutInventedRows() {
        XCTAssertEqual(fixture.input.setups, 1); XCTAssertEqual(controller.viewState, .loading)
        XCTAssertEqual(controller.numberOfSections(in: controller.rootView.tableView), 0)
        XCTAssertTrue(controller.rootView.tableView.refreshControl?.isRefreshing == true)
        XCTAssertFalse(controller.shouldDisplayEmptyState)
    }

    func testActualFlowDeliveryRendersRewardCellAndSummaryAndStopsRefreshing() throws {
        receiveRewards(); let table = controller.rootView.tableView
        XCTAssertEqual(controller.numberOfSections(in: table), 1)
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 1)
        let cell = controller.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(cell is AnalyticsHistoryCell)
        XCTAssertTrue(descendants(cell).compactMap { ($0 as? UILabel)?.text }.contains { $0.contains("1.25") })
        XCTAssertTrue(descendants(controller.rootView.headerView).compactMap { ($0 as? UILabel)?.text }.contains { $0.contains("1.25") })
        XCTAssertFalse(try XCTUnwrap(table.refreshControl).isRefreshing)
        XCTAssertFalse(controller.rootView.headerView.pendingRewardsView.isHidden)
        XCTAssertNotNil(controller.tableView(table, viewForHeaderInSection: 0))
    }

    func testEmptyHistoryShowsOneNativeEmptyRowAndNoHistoryHeader() {
        fixture.data.receive([]); let table = controller.rootView.tableView
        XCTAssertEqual(controller.numberOfSections(in: table), 1)
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 1)
        XCTAssertTrue(controller.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0)) is EmptyStateViewCell)
        XCTAssertNil(controller.tableView(table, viewForHeaderInSection: 0))
        XCTAssertEqual(controller.tableView(table, heightForHeaderInSection: 0), 0)
    }

    func testNativeRewardRowSelectionPassesItsExactRawModelToDetails() throws {
        receiveRewards(); let table = controller.rootView.tableView
        controller.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        let route = try XCTUnwrap(fixture.router.routes.first)
        XCTAssertEqual(fixture.router.routes.count, 1); XCTAssertEqual(route.kind, "details")
        XCTAssertEqual((route.reward as? SubqueryRewardItemData)?.eventId, "visible-reward")
        XCTAssertTrue(route.view === controller)
    }

    func testEmptyAndOutOfRangeRowSelectionsCannotNavigate() {
        let table = controller.rootView.tableView
        controller.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        fixture.data.receive([]); controller.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        receiveRewards()
        for index in [IndexPath(row: 9, section: 0), IndexPath(row: 0, section: 9)] {
            controller.tableView(table, didSelectRowAt: index)
        }
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testNativeRefreshControlFetchesTheCurrentStash() {
        fixture.stash("refresh-owner")
        controller.rootView.tableView.refreshControl?.sendActions(for: .valueChanged)
        XCTAssertEqual(fixture.input.addresses, ["refresh-owner"])
    }

    func testNativePendingRewardsControlRoutesTheCurrentScreen() throws {
        fixture.stash(); receiveRewards()
        controller.rootView.headerView.pendingRewardsView.sendActions(for: .touchUpInside)
        let route = try XCTUnwrap(fixture.router.routes.first)
        XCTAssertEqual(route.kind, "nominator"); XCTAssertEqual(route.address, "reviewed-stash")
        XCTAssertTrue(route.view === controller)
    }

    func testEveryNativePeriodButtonUpdatesTheActualPresenterAndSelection() {
        receiveRewards()
        let buttons = descendants(controller.rootView.headerView.periodView).compactMap { $0 as? AnalyticsPeriodView.Button }
        XCTAssertEqual(buttons.count, AnalyticsPeriod.allCases.count)
        for button in buttons {
            button.sendActions(for: .touchUpInside)
            guard case let .loaded(model) = controller.viewState else { return XCTFail("Expected period reload") }
            XCTAssertEqual(model.selectedPeriod, button.model)
            XCTAssertEqual(buttons.filter(\.isSelected).map(\.model), [button.model])
        }
    }

    func testChartSelectionLocksVerticalScrollUntilUnselected() {
        receiveRewards(); controller.didSelectXValue(0)
        XCTAssertFalse(controller.rootView.tableView.isScrollEnabled)
        XCTAssertFalse(controller.animateChartOnReload)
        controller.didUnselect()
        XCTAssertTrue(controller.rootView.tableView.isScrollEnabled)
        XCTAssertTrue(controller.animateChartOnReload)
    }

    func testErrorScreenShowsTheActualFailureAndRetryUsesTheCurrentStash() throws {
        fixture.stash("retry-owner"); controller.reload(viewState: .error("Retained failure"))
        XCTAssertTrue(controller.shouldDisplayEmptyState)
        let error = try XCTUnwrap(controller.viewForEmptyState as? ErrorStateView)
        XCTAssertEqual(error.errorDescriptionLabel.text, "Retained failure")
        XCTAssertFalse(try XCTUnwrap(controller.rootView.tableView.refreshControl).isRefreshing)
        controller.didRetry(errorView: error)
        XCTAssertEqual(fixture.input.addresses, ["retry-owner"]); XCTAssertEqual(controller.viewState, .loading)
    }

    func testParachainHistoryHidesPendingRewardsAndReturnToRelayRestoresIt() throws {
        let para = AnalyticsRewardsFlowFixture(.parachain); para.receive([para.reward("para")])
        try controller.reload(viewState: .loaded(XCTUnwrap(para.model())))
        XCTAssertTrue(controller.rootView.headerView.pendingRewardsView.isHidden)
        receiveRewards(); XCTAssertFalse(controller.rootView.headerView.pendingRewardsView.isHidden)
    }

    func testLocaleChangeUpdatesNativePeriodTitlesAndPendingRewardTitle() throws {
        receiveRewards()
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de")); controller.applyLocalization()
        let header = controller.rootView.headerView
        XCTAssertEqual(header.pendingRewardsView.rowContentView.titleLabel.text, R.string.localizable.stakingPendingRewards(preferredLanguages: ["de"]))
        let buttons = descendants(header.periodView).compactMap { $0 as? AnalyticsPeriodView.Button }
        for button in buttons {
            XCTAssertEqual(button.imageWithTitleView?.title, button.model.title(for: Locale(identifier: "de")))
        }
    }

    func testMountedChartAndHeaderHaveUsablePositiveGeometry() {
        receiveRewards(); let root = controller.rootView
        XCTAssertGreaterThan(root.headerView.bounds.height, 0); XCTAssertGreaterThan(root.tableView.bounds.width, 0)
        XCTAssertEqual(root.tableView.frame.maxX, root.bounds.maxX, accuracy: 1)
        XCTAssertLessThanOrEqual(root.tableView.frame.maxY, root.bounds.maxY + 1)
    }

    func testPeriodChangeAfterChartSelectionUnlocksScrollingAndResetsAnimation() throws {
        receiveRewards(); controller.didSelectXValue(0)
        let button = try XCTUnwrap(descendants(controller.rootView.headerView.periodView)
            .compactMap { $0 as? AnalyticsPeriodView.Button }.first { $0.model == .month })
        button.sendActions(for: .touchUpInside)
        guard case let .loaded(model) = controller.viewState else { return XCTFail("Expected month model") }
        XCTAssertEqual(model.selectedPeriod, .month)
        XCTAssertFalse(model.chartData.amounts.contains(where: \.selected))
        XCTAssertTrue(controller.rootView.tableView.isScrollEnabled)
        XCTAssertTrue(controller.animateChartOnReload)
    }

    func testEmptyHistoryReplacementClearsChartInteractionLock() {
        receiveRewards(); controller.didSelectXValue(0)
        fixture.data.receive([])
        guard case let .loaded(model) = controller.viewState else { return XCTFail("Expected empty model") }
        XCTAssertTrue(model.isEmpty); XCTAssertTrue(model.chartData.amounts.isEmpty)
        XCTAssertTrue(controller.rootView.tableView.isScrollEnabled)
        XCTAssertTrue(controller.animateChartOnReload)
    }

    func testFailedRefreshAfterChartSelectionUnlocksTheRetryScreen() {
        receiveRewards(); controller.didSelectXValue(0)
        controller.reload(viewState: .error("Retry this request"))
        XCTAssertTrue(controller.rootView.tableView.isScrollEnabled)
        XCTAssertTrue(controller.animateChartOnReload)
        XCTAssertTrue(controller.shouldDisplayEmptyState)
    }
}
