import UIKit
import XCTest
@testable import fearless

@MainActor
final class ContainerTransitionContractTests: XCTestCase {
    func testNonanimatedExpansionMovesPaneToFullBounds() {
        let fixture = ContainerScreenFixture()
        fixture.pane.request(.full, animated: false)
        XCTAssertEqual(fixture.pane.view.frame.origin, .zero)
        XCTAssertEqual(fixture.pane.view.frame.width, UIScreen.main.bounds.width, accuracy: 0.5)
        XCTAssertEqual(fixture.pane.view.frame.height, UIScreen.main.bounds.height, accuracy: 0.5)
        XCTAssertEqual(fixture.view.draggableProgress, 0, accuracy: 0.001)
    }

    func testNonanimatedExpansionNotifiesThePaneOfItsNewState() throws {
        let fixture = ContainerScreenFixture()
        fixture.pane.request(.full, animated: false)
        let change = try XCTUnwrap(fixture.pane.stateChanges.last)
        XCTAssertTrue(change.state == .full)
        XCTAssertFalse(change.animated)
    }

    func testNonanimatedExpansionUsesTheSameHalfOpacityShadowAsAnimatedExpansion() throws {
        let fixture = ContainerScreenFixture()
        fixture.pane.request(.full, animated: false)
        let shadow = try XCTUnwrap(fixture.shadows.first)
        XCTAssertEqual(fixture.shadows.count, 1)
        XCTAssertEqual(shadow.alpha, 0.5, accuracy: 0.001)
        XCTAssertEqual(shadow.frame, fixture.view.view.bounds)
    }

    func testAnimatedExpansionNotifiesPaneAndPlacesShadowDirectlyBehindIt() throws {
        let fixture = ContainerScreenFixture()
        fixture.pane.request(.full, animated: true)
        let change = try XCTUnwrap(fixture.pane.stateChanges.last)
        let shadow = try XCTUnwrap(fixture.shadows.first)
        let siblings = fixture.view.scrollView.subviews
        let shadowIndex = try XCTUnwrap(siblings.firstIndex { $0 === shadow })
        let paneIndex = try XCTUnwrap(siblings.firstIndex { $0 === fixture.pane.view })
        XCTAssertTrue(change.state == .full)
        XCTAssertTrue(change.animated)
        XCTAssertEqual(shadowIndex + 1, paneIndex)
        XCTAssertEqual(shadow.alpha, 0.5, accuracy: 0.001)
        XCTAssertEqual(fixture.pane.view.frame.minY, 0, accuracy: 0.5)
    }

    func testRepeatedExpandedRequestDoesNotDuplicateShadowOrStateNotification() throws {
        let fixture = ContainerScreenFixture()
        fixture.pane.request(.full, animated: true)
        let original = try XCTUnwrap(fixture.shadows.first)
        fixture.pane.request(.full, animated: true)
        XCTAssertEqual(fixture.pane.stateChanges.count, 1)
        XCTAssertEqual(fixture.shadows.count, 1)
        XCTAssertTrue(fixture.shadows.first === original)
    }

    func testNonanimatedCollapseImmediatelyRemovesShadowAndRestoresCompactGeometry() {
        let fixture = ContainerScreenFixture()
        let compact = fixture.pane.view.frame
        fixture.pane.request(.full, animated: false)
        fixture.pane.request(.compact, animated: false)
        XCTAssertEqual(fixture.pane.view.frame, compact)
        XCTAssertTrue(fixture.shadows.isEmpty)
        XCTAssertEqual(fixture.view.draggableProgress, 0, accuracy: 0.001)
    }

    func testAnimatedCollapseRemovesShadowAfterRealCompletionAndNotifiesPane() async throws {
        let fixture = ContainerScreenFixture()
        let compact = fixture.pane.view.frame
        fixture.pane.request(.full, animated: false)
        XCTAssertEqual(fixture.shadows.count, 1)
        fixture.pane.request(.compact, animated: true)
        let removed = expectation(for: NSPredicate { _, _ in fixture.shadows.isEmpty }, evaluatedWith: nil)
        await fulfillment(of: [removed], timeout: 2)
        let change = try XCTUnwrap(fixture.pane.stateChanges.last)
        XCTAssertTrue(change.state == .compact)
        XCTAssertTrue(change.animated)
        XCTAssertEqual(fixture.pane.view.frame, compact)
    }

    func testDisablingShadowStillAllowsExpandedPaneAndStateNotification() {
        let fixture = ContainerScreenFixture(shadow: false)
        fixture.pane.request(.full, animated: true)
        XCTAssertTrue(fixture.shadows.isEmpty)
        XCTAssertEqual(fixture.pane.stateChanges.count, 1)
        XCTAssertEqual(fixture.pane.view.frame.minY, 0, accuracy: 0.5)
        XCTAssertEqual(fixture.pane.view.frame.height, UIScreen.main.bounds.height, accuracy: 0.5)
    }

    func testOnlyThePaneOwnScrollPanCanRecognizeAlongsideContainerPan() throws {
        let fixture = ContainerScreenFixture()
        let pan = try fixture.containerPan()
        let inner = fixture.pane.scrollingContent.panGestureRecognizer
        XCTAssertTrue(fixture.view.gestureRecognizer(pan, shouldRecognizeSimultaneouslyWith: inner))
        XCTAssertFalse(fixture.view.gestureRecognizer(pan, shouldRecognizeSimultaneouslyWith: UIPanGestureRecognizer()))
        XCTAssertFalse(fixture.view.gestureRecognizer(
            pan,
            shouldRecognizeSimultaneouslyWith: fixture.view.scrollView.panGestureRecognizer
        ))
    }

    func testPaneWithoutScrollRecognizerDoesNotAllowAnUnrelatedPan() {
        let pane = ContainerPlainPaneProbe()
        let view = ContainerViewController()
        view.draggable = pane
        view.loadViewIfNeeded()
        XCTAssertFalse(view.gestureRecognizer(
            UIPanGestureRecognizer(),
            shouldRecognizeSimultaneouslyWith: UIPanGestureRecognizer()
        ))
    }
}
