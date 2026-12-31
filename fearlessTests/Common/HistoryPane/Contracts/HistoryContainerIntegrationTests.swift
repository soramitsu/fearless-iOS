import UIKit
import XCTest
@testable import fearless

@MainActor
final class HistoryContainerIntegrationTests: XCTestCase {
    func testNonanimatedExpansionEnablesHistoryScrollingAndItsRealCloseAction() throws {
        let fixture = try HistoryContainerFixture()
        let compact = fixture.pane.view.view.frame
        XCTAssertFalse(fixture.pane.table.isScrollEnabled)
        fixture.container.wantsTransit(to: .full, animating: false)
        XCTAssertEqual(fixture.pane.view.view.frame.minY, 0, accuracy: 0.5)
        XCTAssertTrue(fixture.pane.table.isScrollEnabled)
        XCTAssertFalse(fixture.pane.view.rootView.closeButton.isHidden)
        fixture.pane.view.rootView.closeButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.pane.view.view.frame, compact)
        XCTAssertFalse(fixture.pane.table.isScrollEnabled)
    }

    func testNonanimatedCollapseUpdatesTheHistoryControlsAndClearsItsScrollPosition() throws {
        let fixture = try HistoryContainerFixture()
        fixture.container.wantsTransit(to: .full, animating: true)
        fixture.pane.table.contentOffset.y = 50
        fixture.container.wantsTransit(to: .compact, animating: false)
        XCTAssertFalse(fixture.pane.table.isScrollEnabled)
        XCTAssertTrue(fixture.pane.view.rootView.closeButton.isHidden)
        XCTAssertEqual(fixture.pane.table.contentOffset, .zero)
        XCTAssertTrue(fixture.shadows.isEmpty)
    }

    func testAnimatedExpansionAndRealCloseButtonCompleteTheContainerRoundTrip() async throws {
        let fixture = try HistoryContainerFixture()
        let compact = fixture.pane.view.view.frame
        fixture.container.wantsTransit(to: .full, animating: true)
        XCTAssertTrue(fixture.pane.table.isScrollEnabled)
        XCTAssertEqual(fixture.pane.view.rootView.closeButton.alpha, 1, accuracy: 0.001)
        XCTAssertEqual(fixture.shadows.count, 1)
        fixture.pane.view.rootView.closeButton.sendActions(for: .touchUpInside)
        let completed = expectation(for: NSPredicate { _, _ in fixture.shadows.isEmpty }, evaluatedWith: nil)
        await fulfillment(of: [completed], timeout: 2)
        XCTAssertEqual(fixture.pane.view.view.frame, compact)
        XCTAssertFalse(fixture.pane.table.isScrollEnabled)
        XCTAssertTrue(fixture.pane.view.rootView.closeButton.isHidden)
    }

    func testContainerRefreshReachesTheActualAccountControllerWithoutDiscardingHistoryRows() throws {
        let fixture = try HistoryContainerFixture()
        fixture.pane.reload([HistoryPaneModels.section("Today", ["retained"])])
        fixture.container.refreshControl.beginRefreshing()
        fixture.container.refreshControl.sendActions(for: .valueChanged)
        XCTAssertFalse(fixture.container.refreshControl.isRefreshing)
        XCTAssertEqual(fixture.accountOutput.refreshes, 1)
        XCTAssertEqual(fixture.accountOutput.setups, 1)
        XCTAssertEqual(fixture.pane.output.setups, 1)
        XCTAssertEqual(fixture.pane.table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(try fixture.pane.cell(row: 0).addressLabel.text, "Address retained")
    }

    func testContainerPanCoordinatesWithTheActualHistoryTableRecognizer() throws {
        let fixture = try HistoryContainerFixture()
        let pan = try XCTUnwrap(fixture.pane.view.view.gestureRecognizers?.compactMap {
            $0 as? UIPanGestureRecognizer
        }.first { $0.delegate === fixture.container })
        XCTAssertTrue(fixture.pane.view.delegate === fixture.container)
        XCTAssertTrue(fixture.container.gestureRecognizer(
            pan, shouldRecognizeSimultaneouslyWith: fixture.pane.table.panGestureRecognizer
        ))
        XCTAssertFalse(fixture.container.gestureRecognizer(
            pan, shouldRecognizeSimultaneouslyWith: fixture.container.scrollView.panGestureRecognizer
        ))
        XCTAssertTrue(fixture.account.parent === fixture.container)
        XCTAssertTrue(fixture.pane.view.parent === fixture.container)
        XCTAssertTrue(fixture.balance.parent === fixture.account)
    }

    func testRetainedPresenterDoesNotKeepTheEmbeddedHistoryAndContainerAlive() throws {
        var retainedOutput: HistoryPaneOutput?
        weak var releasedHistory: WalletTransactionHistoryViewController?
        weak var releasedContainer: ContainerViewController?
        try autoreleasepool {
            let fixture = try HistoryContainerFixture()
            retainedOutput = fixture.pane.output
            releasedHistory = fixture.pane.view
            releasedContainer = fixture.container
            XCTAssertTrue(retainedOutput?.receivedView === fixture.pane.view)
        }
        XCTAssertNil(releasedContainer)
        XCTAssertNil(releasedHistory)
        XCTAssertNil(retainedOutput?.receivedView)
        XCTAssertEqual(retainedOutput?.setups, 1)
    }
}
