import UIKit
import XCTest
@testable import fearless

@MainActor
final class ContainerLayoutContractTests: XCTestCase {
    func testContentAndScrollSurfaceUseTheScreenSizedContainer() {
        let fixture = ContainerScreenFixture()
        XCTAssertEqual(fixture.content.view.frame.minX, 0, accuracy: 0.5)
        XCTAssertEqual(fixture.content.view.frame.minY, 0, accuracy: 0.5)
        XCTAssertEqual(fixture.content.view.frame.width, UIScreen.main.bounds.width, accuracy: 0.5)
        XCTAssertEqual(fixture.content.view.frame.height, UIScreen.main.bounds.height, accuracy: 0.5)
        XCTAssertEqual(fixture.view.scrollView.frame, fixture.view.view.bounds)
    }

    func testCompactPaneStartsBelowPreferredContentWithTheDesignGap() {
        let fixture = ContainerScreenFixture(height: 120)
        XCTAssertEqual(fixture.pane.view.frame.minY, 136, accuracy: 0.5)
        XCTAssertEqual(fixture.pane.view.frame.width, UIScreen.main.bounds.width, accuracy: 0.5)
        XCTAssertEqual(fixture.pane.view.frame.height, UIScreen.main.bounds.height - 120, accuracy: 0.5)
        XCTAssertEqual(fixture.view.draggableProgress, 0, accuracy: 0.001)
        XCTAssertTrue(fixture.shadows.isEmpty)
    }

    func testShortContentReservesRemainingHeightAsBottomPadding() {
        let fixture = ContainerScreenFixture(height: 120)
        XCTAssertEqual(fixture.content.contentInsets.top, fixture.view.view.safeAreaInsets.top, accuracy: 0.5)
        XCTAssertEqual(fixture.content.contentInsets.bottom, UIScreen.main.bounds.height - 120, accuracy: 0.5)
        XCTAssertFalse(fixture.content.insetAnimations.contains(true))
    }

    func testTallContentKeepsMinimumBottomPaddingInsteadOfNegativeRemainingHeight() {
        let fixture = ContainerScreenFixture(height: UIScreen.main.bounds.height * 2)
        XCTAssertEqual(fixture.content.contentInsets.bottom, 60, accuracy: 0.5)
        XCTAssertEqual(fixture.pane.view.frame.minY, UIScreen.main.bounds.height - 44, accuracy: 0.5)
        XCTAssertEqual(fixture.pane.view.frame.height, 60, accuracy: 0.5)
    }

    func testPaneReceivesDistinctFullAndCompactTopInsets() throws {
        let fixture = ContainerScreenFixture()
        let full = try fixture.latestInsets(for: .full)
        let compact = try fixture.latestInsets(for: .compact)
        XCTAssertEqual(full, fixture.view.inheritedInsets)
        XCTAssertEqual(compact.top, 8, accuracy: 0.5)
        XCTAssertEqual(compact.bottom, full.bottom, accuracy: 0.5)
        XCTAssertEqual(compact.left, full.left, accuracy: 0.5)
        XCTAssertEqual(compact.right, full.right, accuracy: 0.5)
    }

    func testReducedVisibleHeightIsIncludedInBothPaneBottomInsets() throws {
        let fixture = ContainerScreenFixture()
        let previous = try fixture.latestInsets(for: .full)
        fixture.view.view.frame.size.height -= 120
        fixture.view.viewWillLayoutSubviews()
        let full = try fixture.latestInsets(for: .full)
        let compact = try fixture.latestInsets(for: .compact)
        XCTAssertEqual(full.bottom - previous.bottom, 120, accuracy: 0.5)
        XCTAssertEqual(compact.bottom, full.bottom, accuracy: 0.5)
        XCTAssertEqual(full, fixture.view.inheritedInsets)
        XCTAssertEqual(compact.top, 8, accuracy: 0.5)
    }

    func testUnchangedBoundsDoNotRepeatInsetDeliveryDuringLayout() {
        let fixture = ContainerScreenFixture()
        let contentUpdates = fixture.content.insetAnimations.count
        let paneUpdates = fixture.pane.insetChanges.count
        fixture.view.viewWillLayoutSubviews()
        fixture.view.viewWillLayoutSubviews()
        XCTAssertEqual(fixture.content.insetAnimations.count, contentUpdates)
        XCTAssertEqual(fixture.pane.insetChanges.count, paneUpdates)
    }

    func testHeightNotificationMovesCompactPaneAndAnimatesUpdatedContentInsets() {
        let fixture = ContainerScreenFixture(height: 120)
        let originalFrame = fixture.pane.view.frame
        let originalBottom = fixture.content.contentInsets.bottom
        fixture.content.changePreferredHeight(to: 240)
        XCTAssertEqual(fixture.pane.view.frame.minY - originalFrame.minY, 120, accuracy: 0.5)
        XCTAssertEqual(originalBottom - fixture.content.contentInsets.bottom, 120, accuracy: 0.5)
        XCTAssertEqual(fixture.content.insetAnimations.last, true)
        XCTAssertEqual(fixture.content.view.frame.height, UIScreen.main.bounds.height, accuracy: 0.5)
    }

    func testShrinkingContentRestoresSpaceToTheCompactPane() {
        let fixture = ContainerScreenFixture(height: 240)
        let originalFrame = fixture.pane.view.frame
        fixture.content.changePreferredHeight(to: 120)
        XCTAssertEqual(originalFrame.minY - fixture.pane.view.frame.minY, 120, accuracy: 0.5)
        XCTAssertEqual(fixture.pane.view.frame.height - originalFrame.height, 120, accuracy: 0.5)
        XCTAssertEqual(fixture.content.insetAnimations.last, true)
    }

    func testHeightNotificationKeepsExpandedPaneFullSize() {
        let fixture = ContainerScreenFixture()
        fixture.pane.request(.full, animated: false)
        fixture.content.changePreferredHeight(to: 240)
        XCTAssertEqual(fixture.pane.view.frame.minY, 0, accuracy: 0.5)
        XCTAssertEqual(fixture.pane.view.frame.height, UIScreen.main.bounds.height, accuracy: 0.5)
        XCTAssertEqual(fixture.content.contentInsets.bottom, UIScreen.main.bounds.height - 240, accuracy: 0.5)
    }

    func testSafeAreaLifecycleRefreshesBothCollaboratorsFromCurrentInsets() throws {
        let fixture = ContainerScreenFixture()
        let contentUpdates = fixture.content.insetAnimations.count
        let paneUpdates = fixture.pane.insetChanges.count
        fixture.view.viewSafeAreaInsetsDidChange()
        XCTAssertEqual(fixture.content.insetAnimations.count, contentUpdates + 1)
        XCTAssertEqual(fixture.pane.insetChanges.count, paneUpdates + 2)
        XCTAssertEqual(try fixture.latestInsets(for: .full), fixture.view.inheritedInsets)
        XCTAssertEqual(try fixture.latestInsets(for: .compact).top, 8, accuracy: 0.5)
    }
}
