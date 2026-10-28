import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

final class WalletHistoryScreenCoverageTests: XCTestCase {
    func testSetupConnectsPresenterTableAndFilterActionsOnce() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.presenter.setups, 1)
        XCTAssertTrue(fixture.view.rootView.tableView.delegate === fixture.view)
        XCTAssertTrue(fixture.view.rootView.tableView.dataSource === fixture.view)
        fixture.view.rootView.filterButton.sendActions(for: .touchUpInside)
        fixture.view.didSelect(2)
        XCTAssertEqual(fixture.presenter.filters, 1)
        XCTAssertEqual(fixture.presenter.segments, [2])
    }

    func testLoadingHasNoRowsAndDoesNotShowAnEmptyResult() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.didReceive(state: .loading)
        XCTAssertTrue(fixture.view.rootView.tableView.isHidden)
        XCTAssertEqual(fixture.view.numberOfSections(in: fixture.table), 0)
        XCTAssertEqual(fixture.view.tableView(fixture.table, numberOfRowsInSection: 0), 0)
        XCTAssertFalse(fixture.view.shouldDisplayEmptyState)
    }

    func testReloadedRowsBindTransactionDetailsAndRouteSelection() throws {
        let fixture = try HistoryScreenFixture()
        fixture.receive(ids: ["first", "second"])
        XCTAssertEqual(fixture.view.numberOfSections(in: fixture.table), 1)
        XCTAssertEqual(fixture.view.tableView(fixture.table, numberOfRowsInSection: 0), 2)
        let path = IndexPath(row: 1, section: 0)
        let cell = fixture.view.tableView(fixture.table, cellForRowAt: path)
        XCTAssertTrue(cell is WalletTransactionHistoryCell)
        XCTAssertNotNil(fixture.view.tableView(fixture.table, viewForHeaderInSection: 0))
        fixture.view.tableView(fixture.table, didSelectRowAt: path)
        XCTAssertEqual(fixture.presenter.selectedIDs, ["second"])
        XCTAssertFalse(fixture.view.shouldDisplayEmptyState)
    }

    func testReloadEmptyRemovesOldTableRowsAndShowsEmptyState() throws {
        let fixture = try HistoryScreenFixture()
        fixture.receive(ids: ["old"])
        fixture.receive(ids: [])
        XCTAssertEqual(fixture.view.numberOfSections(in: fixture.table), 0)
        XCTAssertTrue(fixture.view.shouldDisplayEmptyState)
        XCTAssertTrue(fixture.table.isHidden)
    }

    func testEachFilteringModeShowsExactlyItsOwnControls() throws {
        let fixture = try HistoryScreenFixture()
        for mode in [WalletTransactionHistoryViewFilterMode.single, .multiple, .disabled, .single] {
            fixture.receive(ids: ["row"], mode: mode)
            XCTAssertEqual(fixture.view.rootView.filterButton.isHidden, mode != .multiple)
            XCTAssertEqual(fixture.view.rootView.typeSwitcherContainer.isHidden, mode != .single)
            XCTAssertEqual(fixture.view.rootView.separatorView.isHidden, mode != .multiple)
        }
    }

    func testUnsupportedAndUnavailableRemovePreviousFilteringControls() throws {
        let fixture = try HistoryScreenFixture()
        for state in [WalletTransactionHistoryViewState.unsupported, .unavailable] {
            for mode in [WalletTransactionHistoryViewFilterMode.single, .multiple] {
                fixture.receive(ids: ["row"], mode: mode)
                fixture.view.didReceive(state: state)
                XCTAssertTrue(fixture.view.rootView.filterButton.isHidden)
                XCTAssertTrue(fixture.view.rootView.typeSwitcherContainer.isHidden)
                XCTAssertTrue(fixture.view.rootView.separatorView.isHidden)
                XCTAssertTrue(fixture.view.shouldDisplayEmptyState)
                XCTAssertEqual(fixture.view.numberOfSections(in: fixture.table), 0)
            }
        }
    }

    func testUnsupportedAndUnavailableUseDifferentExplanations() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.didReceive(state: .unsupported)
        let unsupported = try XCTUnwrap(fixture.view.titleForEmptyState)
        fixture.view.didReceive(state: .unavailable)
        let unavailable = try XCTUnwrap(fixture.view.titleForEmptyState)
        XCTAssertNotEqual(unsupported, unavailable)
        XCTAssertFalse(unsupported.isEmpty)
        XCTAssertFalse(unavailable.isEmpty)
    }

    func testDragGestureIsAvailableOnlyAtTopOfExpandedHistory() throws {
        let fixture = try HistoryScreenFixture()
        fixture.table.contentOffset.y = 20
        XCTAssertTrue(fixture.view.canDrag(from: .compact))
        XCTAssertFalse(fixture.view.canDrag(from: .full))
        fixture.table.contentOffset.y = 0
        XCTAssertTrue(fixture.view.canDrag(from: .full))
        XCTAssertTrue(fixture.view.draggableView === fixture.view.view)
        XCTAssertTrue(fixture.view.scrollPanRecognizer === fixture.table.panGestureRecognizer)
    }

    func testExpandedAndCompactStatesRestoreScrollingAndHeaderVisibility() throws {
        let fixture = try HistoryScreenFixture()
        for animated in [false, true] {
            fixture.view.set(dragableState: .full, animated: animated)
            XCTAssertTrue(fixture.table.isScrollEnabled)
            XCTAssertFalse(fixture.view.rootView.closeButton.isHidden)
            XCTAssertEqual(fixture.view.rootView.closeButton.alpha, 1)
            fixture.view.set(dragableState: .compact, animated: animated)
            XCTAssertFalse(fixture.table.isScrollEnabled)
            XCTAssertTrue(fixture.view.rootView.closeButton.isHidden)
            XCTAssertEqual(fixture.view.rootView.panIndicatorView.alpha, 1)
        }
    }

    func testCloseOnlyRequestsCollapseWhenCurrentlyExpanded() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.rootView.closeButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.delegate.collapses, 0)
        fixture.view.set(dragableState: .full, animated: false)
        fixture.view.rootView.closeButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.delegate.collapses, 1)
    }

    func testStateTransitionAppliesTheCorrectSavedBottomInsets() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.set(contentInsets: UIEdgeInsets(top: 0, left: 0, bottom: 10, right: 0), for: .compact)
        fixture.view.set(contentInsets: UIEdgeInsets(top: 44, left: 0, bottom: 40, right: 0), for: .full)
        XCTAssertEqual(fixture.table.contentInset.bottom, 10)
        fixture.view.set(dragableState: .full, animated: false)
        XCTAssertEqual(fixture.table.contentInset.bottom, 40)
        XCTAssertEqual(fixture.view.displayInsetsForEmptyState.bottom, 40)
        fixture.view.set(dragableState: .compact, animated: false)
        XCTAssertEqual(fixture.table.contentInset.bottom, 10)
    }

    func testHiddenHeaderRestoresOriginalNavigationItemsAfterCollapse() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.headerType = .hidden
        let left = UIBarButtonItem(title: "Original left", style: .plain, target: nil, action: nil)
        let right = UIBarButtonItem(title: "Original right", style: .plain, target: nil, action: nil)
        let item = fixture.delegate.item
        item.title = "Original title"
        item.leftBarButtonItem = left
        item.rightBarButtonItem = right
        fixture.view.set(dragableState: .full, animated: false)
        XCTAssertNotEqual(item.title, "Original title")
        XCTAssertFalse(item.leftBarButtonItem === left)
        fixture.view.set(dragableState: .full, animated: false)
        fixture.view.set(dragableState: .compact, animated: false)
        XCTAssertEqual(item.title, "Original title")
        XCTAssertTrue(item.leftBarButtonItem === left)
        XCTAssertTrue(item.rightBarButtonItem === right)
    }

    func testHiddenHeaderFilterActionUsesFilterIcon() throws {
        let fixture = try HistoryScreenFixture()
        fixture.receive(ids: ["row"])
        fixture.view.headerType = .hidden
        fixture.view.set(dragableState: .full, animated: false)
        XCTAssertEqual(fixture.delegate.item.rightBarButtonItem?.image, R.image.iconFilter())
    }

    func testHeaderAnimationUsesBothModesAndRetainsSuppliedFrame() throws {
        let fixture = try HistoryScreenFixture()
        let frame = CGRect(x: 0, y: 10, width: 390, height: 600)
        for mode in [HistoryHeaderType.bar, .hidden] {
            fixture.view.headerType = mode
            fixture.view.animate(progress: 0, from: .compact, to: .full, finalFrame: frame)
            XCTAssertEqual(fixture.view.view.frame, frame)
            XCTAssertEqual(fixture.view.rootView.backgroundImageView.alpha, 0)
            fixture.view.animate(progress: 1, from: .compact, to: .full, finalFrame: frame)
            XCTAssertEqual(fixture.view.rootView.backgroundImageView.alpha, 1)
            fixture.view.animate(progress: 1, from: .full, to: .compact, finalFrame: frame)
            XCTAssertEqual(fixture.view.rootView.backgroundImageView.alpha, 0)
        }
    }

    func testPaginationStartsOnlyAfterReachingThreshold() throws {
        let fixture = try HistoryScreenFixture()
        fixture.receive(ids: ["row"])
        fixture.presenter.pages = 0
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 100))
        scroll.contentSize = CGSize(width: 390, height: 1000)
        for offset: CGFloat in [0, 849, 850] {
            scroll.contentOffset.y = offset
            fixture.view.scrollViewDidScroll(scroll)
        }
        XCTAssertEqual(fixture.presenter.pages, 0)
        scroll.contentOffset.y = 851
        fixture.view.scrollViewDidScroll(scroll)
        XCTAssertEqual(fixture.presenter.pages, 1)
    }

    func testUnavailableHistoryDoesNotRequestMorePagesFromScrollCallbacks() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.didReceive(state: .unavailable)
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 100))
        fixture.view.scrollViewDidScroll(scroll)
        XCTAssertEqual(fixture.presenter.pages, 0)
    }

    func testLocalizationRefreshesHeaderAndEmptyDescription() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.didReceive(state: .unavailable)
        let before = fixture.view.titleForEmptyState
        fixture.locale.selectedLocalization = "ja"
        fixture.view.applyLocalization()
        XCTAssertEqual(fixture.view.rootView.locale.identifier, "ja")
        XCTAssertNotEqual(fixture.view.titleForEmptyState, before)
        XCTAssertEqual(
            fixture.view.rootView.titleLabel.text,
            R.string.localizable.transactionListHeader(preferredLanguages: ["ja"])
        )
    }

    func testHiddenHeaderFilteringTracksLoadedAndErrorStates() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.headerType = .hidden
        fixture.view.set(dragableState: .full, animated: false)
        XCTAssertNil(fixture.delegate.item.rightBarButtonItem)
        for mode in [WalletTransactionHistoryViewFilterMode.multiple, .single, .disabled, .multiple] {
            fixture.receive(ids: ["row"], mode: mode)
            XCTAssertEqual(fixture.delegate.item.rightBarButtonItem != nil, mode == .multiple)
        }
        for state in [WalletTransactionHistoryViewState.unsupported, .unavailable, .loading] {
            fixture.receive(ids: ["row"])
            fixture.view.didReceive(state: state)
            XCTAssertNil(fixture.delegate.item.rightBarButtonItem)
        }
        fixture.receive(ids: ["restored"])
        XCTAssertNotNil(fixture.delegate.item.rightBarButtonItem)
    }

    func testUpdatingCurrentInsetsRelayoutsAnAlreadyVisibleEmptyState() throws {
        let fixture = try HistoryScreenFixture()
        fixture.view.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        fixture.view.didReceive(state: .unavailable)
        for state in [DraggableState.compact, .full] {
            fixture.view.set(dragableState: state, animated: false)
            for bottom: CGFloat in [20, 60] {
                fixture.view.set(
                    contentInsets: UIEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0),
                    for: state
                )
                fixture.view.view.layoutIfNeeded()
                let content = fixture.view.rootView.contentView
                let empty = try XCTUnwrap(content.subviews.last { $0 is EmptyStateView })
                XCTAssertEqual(content.bounds.height - empty.frame.maxY, bottom, accuracy: 0.1)
            }
        }
    }
}
