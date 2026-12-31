import UIKit
import XCTest
@testable import fearless

@MainActor
final class ContainerLifecycleContractTests: XCTestCase {
    func testLoadingInstallsContentAndPaneAsChildControllersAndScrollSubviews() {
        let fixture = ContainerScreenFixture()
        XCTAssertTrue(fixture.view.scrollView.superview === fixture.view.view)
        XCTAssertTrue(fixture.content.parent === fixture.view)
        XCTAssertTrue(fixture.pane.parent === fixture.view)
        XCTAssertTrue(fixture.content.view.superview === fixture.view.scrollView)
        XCTAssertTrue(fixture.pane.view.superview === fixture.view.scrollView)
        XCTAssertEqual(fixture.view.children.count, 2)
        XCTAssertEqual(fixture.content.view.autoresizingMask, [])
        XCTAssertEqual(fixture.pane.view.autoresizingMask, [])
    }

    func testLoadingRegistersObserverTransitionAndReloadDelegates() {
        let fixture = ContainerScreenFixture()
        XCTAssertTrue(fixture.content.observable.observers.compactMap(\.observer).first === fixture.view)
        XCTAssertEqual(fixture.content.observable.observers.count, 1)
        XCTAssertTrue(fixture.content.reloadableDelegate === fixture.view)
        XCTAssertTrue(fixture.pane.reloadableDelegate === fixture.view)
        XCTAssertTrue(fixture.pane.delegate === fixture.view)
    }

    func testLoadingAgainDoesNotDuplicateChildrenObserverOrPanRecognizer() {
        let fixture = ContainerScreenFixture()
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.view.children.count, 2)
        XCTAssertEqual(fixture.content.observable.observers.count, 1)
        XCTAssertEqual(fixture.pane.view.gestureRecognizers?.filter { $0 is UIPanGestureRecognizer }.count, 1)
    }

    func testInstalledPanRecognizerUsesOneTouchAndTheRealContainerDelegate() throws {
        let fixture = ContainerScreenFixture()
        let pan = try fixture.containerPan()
        XCTAssertTrue(pan.view === fixture.pane.view)
        XCTAssertTrue(pan.delegate === fixture.view)
        XCTAssertEqual(pan.minimumNumberOfTouches, 1)
        XCTAssertEqual(pan.maximumNumberOfTouches, 1)
    }

    func testEmptyContainerStillLoadsItsRefreshableScrollSurface() {
        let view = ContainerViewController()
        view.loadViewIfNeeded()
        XCTAssertTrue(view.scrollView.superview === view.view)
        XCTAssertTrue(view.refreshControl.superview === view.scrollView)
        XCTAssertTrue(view.scrollView.alwaysBounceVertical)
        XCTAssertTrue(view.scrollView.bounces)
        XCTAssertTrue(view.children.isEmpty)
        XCTAssertEqual(view.draggableProgress, 0)
        XCTAssertNil(view.presentationNavigationItem)
    }

    func testPlainViewCollaboratorsAreEmbeddedWithoutInventingChildControllers() {
        let content = ContainerPlainContentProbe()
        let pane = ContainerPlainPaneProbe()
        let view = ContainerViewController()
        view.content = content
        view.draggable = pane
        view.loadViewIfNeeded()
        XCTAssertTrue(view.children.isEmpty)
        XCTAssertTrue(content.contentView.superview === view.scrollView)
        XCTAssertTrue(pane.draggableView.superview === view.scrollView)
        XCTAssertTrue(pane.delegate === view)
        XCTAssertGreaterThanOrEqual(pane.insets.count, 2)
        XCTAssertGreaterThan(content.contentView.bounds.width, 0)
    }

    func testContentControllerReceivesCompletedContainmentAfterEmbedding() {
        let fixture = ContainerScreenFixture()
        XCTAssertTrue(fixture.content.view.superview === fixture.view.scrollView)
        XCTAssertEqual(fixture.content.completedParentAdditions, 1)
        XCTAssertTrue(fixture.content.completedParent === fixture.view)
        XCTAssertEqual(fixture.content.embeddedAtParentAddition, [true])
    }

    func testPaneControllerReceivesCompletedContainmentAfterEmbedding() {
        let fixture = ContainerScreenFixture()
        XCTAssertTrue(fixture.pane.view.superview === fixture.view.scrollView)
        XCTAssertEqual(fixture.pane.completedParentAdditions, 1)
        XCTAssertTrue(fixture.pane.completedParent === fixture.view)
        XCTAssertEqual(fixture.pane.embeddedAtParentAddition, [true])
    }

    func testRetainingCollaboratorsDoesNotRetainTheirContainerThroughObserversOrDelegates() {
        let content = ContainerContentProbe()
        let pane = ContainerPaneProbe()
        weak var released: ContainerViewController?
        autoreleasepool {
            let view = ContainerViewController()
            view.content = content
            view.draggable = pane
            view.loadViewIfNeeded()
            released = view
        }
        XCTAssertNil(released)
        XCTAssertNil(content.reloadableDelegate)
        XCTAssertNil(pane.delegate)
        XCTAssertNil(pane.reloadableDelegate)
        XCTAssertTrue(content.observable.observers.compactMap(\.observer).isEmpty)
    }

    func testDashboardPresenterSetupRunsOnceAfterContainerCollaboratorsAreInstalled() {
        let output = ContainerDashboardOutput()
        let view = WalletChainAccountDashboardViewController(presenter: output)
        let content = ContainerContentProbe()
        let pane = ContainerPaneProbe()
        view.content = content
        view.draggable = pane
        var installedAtSetup = false
        output.onSetup = { [weak view] in
            installedAtSetup = view != nil && content.parent === view && pane.parent === view && pane.delegate === view
        }
        view.loadViewIfNeeded()
        view.loadViewIfNeeded()
        XCTAssertEqual(output.setups, 1)
        XCTAssertTrue(installedAtSetup)
        XCTAssertTrue(view.view is WalletChainAccountDashboardViewLayout)
    }
}
