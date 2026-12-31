import UIKit
import XCTest
@testable import fearless

@MainActor
final class ContainerReloadContractTests: XCTestCase {
    func testPullToRefreshEndsTheSpinnerAndReloadsContentOnce() {
        let fixture = ContainerScreenFixture()
        let window = attachToVisibleWindow(fixture.view)
        defer { window.isHidden = true; window.rootViewController = nil }
        fixture.view.refreshControl.beginRefreshing()
        XCTAssertTrue(fixture.view.refreshControl.isRefreshing)
        fixture.view.refreshControl.sendActions(for: .valueChanged)
        XCTAssertFalse(fixture.view.refreshControl.isRefreshing)
        XCTAssertEqual(fixture.content.reloadCount, 1)
        XCTAssertEqual(fixture.pane.reloadCount, 0)
    }

    func testContentReloadNotificationReloadsThePaneWithoutReenteringContent() {
        let fixture = ContainerScreenFixture()
        fixture.content.notifyReloadStarted()
        XCTAssertEqual(fixture.pane.reloadCount, 1)
        XCTAssertEqual(fixture.content.reloadCount, 0)
    }

    func testPaneReloadNotificationReloadsContentWithoutReenteringPane() {
        let fixture = ContainerScreenFixture()
        fixture.pane.notifyReloadStarted()
        XCTAssertEqual(fixture.content.reloadCount, 1)
        XCTAssertEqual(fixture.pane.reloadCount, 0)
    }

    func testPlainNonreloadableContentStillAllowsRefreshSpinnerToEnd() {
        let content = ContainerPlainContentProbe()
        let pane = ContainerPaneProbe()
        let view = ContainerViewController()
        view.content = content
        view.draggable = pane
        view.loadViewIfNeeded()
        let window = attachToVisibleWindow(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        view.refreshControl.beginRefreshing()
        XCTAssertTrue(view.refreshControl.isRefreshing)
        view.refreshControl.sendActions(for: .valueChanged)
        XCTAssertFalse(view.refreshControl.isRefreshing)
        XCTAssertEqual(pane.reloadCount, 0)
        XCTAssertTrue(content.contentView.superview === view.scrollView)
    }

    func testRefreshWithoutContentEndsTheSpinner() {
        let view = ContainerViewController()
        view.loadViewIfNeeded()
        let window = attachToVisibleWindow(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        view.refreshControl.beginRefreshing()
        XCTAssertTrue(view.refreshControl.isRefreshing)
        view.refreshControl.sendActions(for: .valueChanged)
        XCTAssertFalse(view.refreshControl.isRefreshing)
        XCTAssertTrue(view.children.isEmpty)
    }

    private func attachToVisibleWindow(_ controller: ContainerViewController) -> UIWindow {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        controller.scrollView.setContentOffset(CGPoint(x: 0, y: -120), animated: false)
        XCTAssertTrue(controller.refreshControl.window === window)
        return window
    }
}
