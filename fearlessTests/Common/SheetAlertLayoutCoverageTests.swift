import UIKit
import XCTest
@testable import fearless

final class SheetAlertLayoutCoverageTests: XCTestCase {
    func testActionClosesBeforeRunningHandlerExactlyOnce() {
        var events: [String] = []
        let action = SheetAlertPresentableAction(title: "Confirm") { events.append("confirm") }
        let view = SheetAlertViewLayout(viewModel: model(actions: [action]))
        view.closeButton.addAction(UIAction { _ in events.append("close") }, for: .touchUpInside)
        action.button.sendActions(for: .touchUpInside)
        XCTAssertEqual(events, ["close", "confirm"])
        XCTAssertTrue(action.button.isDescendant(of: view))
    }

    func testMultipleActionsKeepIndependentHandlersAndOrder() {
        var events: [String] = []
        let first = SheetAlertPresentableAction(title: "First") { events.append("first") }
        let second = SheetAlertPresentableAction(title: "Second") { events.append("second") }
        let view = SheetAlertViewLayout(viewModel: model(actions: [first, second]))
        second.button.sendActions(for: .touchUpInside)
        first.button.sendActions(for: .touchUpInside)
        XCTAssertEqual(events, ["second", "first"])
        let buttons = descendants(view).compactMap { $0 as? TriangularedButton }
        XCTAssertEqual(buttons.compactMap { $0.imageWithTitleView?.title }, ["First", "Second", "Dismiss"])
    }

    func testCloseActionRemainsAvailableWithoutCustomActions() throws {
        let view = SheetAlertViewLayout(viewModel: model(actions: []))
        let button = try XCTUnwrap(descendants(view).compactMap { $0 as? TriangularedButton }.first)
        XCTAssertEqual(button.imageWithTitleView?.title, "Dismiss")
        var closed = 0
        view.closeButton.addAction(UIAction { _ in closed += 1 }, for: .touchUpInside)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(closed, 1)
    }

    func testHorizontalAndVerticalActionsKeepFullTapHeight() {
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            let actions = [SheetAlertPresentableAction(title: "First"), SheetAlertPresentableAction(title: "Second")]
            let view = SheetAlertViewLayout(viewModel: model(actions: actions, axis: axis))
            view.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
            view.layoutIfNeeded()
            for action in actions {
                XCTAssertGreaterThanOrEqual(action.button.frame.height, 44)
                XCTAssertGreaterThan(action.button.frame.width, 0)
            }
            if axis == .horizontal {
                XCTAssertEqual(actions[0].button.frame.width, actions[1].button.frame.width, accuracy: 0.5)
            }
        }
    }

    func testActionStylesAndTitleAreAppliedWithoutChangingHandlers() {
        let action = SheetAlertPresentableAction(title: "Remove", style: .warningStyle)
        let view = SheetAlertViewLayout(viewModel: model(actions: [action]))
        XCTAssertEqual(action.button.imageWithTitleView?.title, "Remove")
        XCTAssertEqual(
            action.button.imageWithTitleView?.titleColor,
            SheetAlertPresentableActionStyle.warningStyle.titleColor
        )
        XCTAssertEqual(
            action.button.triangularedView?.fillColor,
            SheetAlertPresentableActionStyle.warningStyle.backgroundColor
        )
        XCTAssertTrue(action.button.isDescendant(of: view))
    }

    func testInfoAlertOmitsDismissAndActionControls() {
        let view = SheetAlertViewLayout(viewModel: SheetAlertPresentableViewModel(
            title: "Info",
            message: "Details",
            actions: [],
            isInfo: true,
            closeAction: nil
        ))
        XCTAssertNil(view.closeButton.superview)
        XCTAssertTrue(descendants(view).compactMap { $0 as? TriangularedButton }.isEmpty)
        let labels = descendants(view).compactMap { ($0 as? UILabel)?.text }
        XCTAssertTrue(labels.contains("Info"))
        XCTAssertTrue(labels.contains("Details"))
    }

    func testMissingMessageAndIconStillRenderTitleAndDismiss() {
        let view = SheetAlertViewLayout(viewModel: SheetAlertPresentableViewModel(
            title: "Title",
            message: nil,
            actions: [],
            closeAction: "Dismiss",
            icon: nil
        ))
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        view.layoutIfNeeded()
        XCTAssertTrue(descendants(view).compactMap { ($0 as? UILabel)?.text }.contains("Title"))
        XCTAssertNotNil(view.closeButton.superview)
    }

    func testLongMessageScrollsThenReturnsInlineWhenWindowExpands() throws {
        let message = String(repeating: "Long warning. ", count: 35)
        let action = SheetAlertPresentableAction(title: "Continue")
        let view = SheetAlertViewLayout(viewModel: model(actions: [action], message: message))
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 560, height: 420))
        container.addSubview(view)
        view.frame = container.bounds
        view.layoutIfNeeded()
        let label = try XCTUnwrap(descendants(view).compactMap { $0 as? UILabel }.first { $0.text == message })
        let scroll = try XCTUnwrap(descendants(view).compactMap { $0 as? ScrollableContainerView }.first)
        XCTAssertTrue(label.isDescendant(of: scroll))
        XCTAssertFalse(scroll.isHidden)
        let compactHeight = scroll.constraints.first { $0.firstAttribute == .height && $0.isActive }
        XCTAssertNotNil(compactHeight)
        XCTAssertGreaterThanOrEqual(action.button.frame.height, 44)

        container.frame.size.height = 1400
        view.frame = container.bounds
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertFalse(label.isDescendant(of: scroll))
        XCTAssertTrue(scroll.isHidden)
        XCTAssertFalse(compactHeight?.isActive ?? true)

        container.frame.size.height = 420
        view.frame = container.bounds
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertTrue(label.isDescendant(of: scroll))
        XCTAssertFalse(scroll.isHidden)
        XCTAssertEqual(scroll.constraints.filter { $0.firstAttribute == .height && $0.isActive }.count, 1)
    }

    func testRepeatedLongMessageLayoutDoesNotAccumulateConstraints() {
        let view = SheetAlertViewLayout(viewModel: model(
            actions: [],
            message: String(repeating: "Long warning. ", count: 80)
        ))
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 2000)
        // Direct layout passes isolate idempotence from a parent layout cycle.
        view.layoutSubviews()
        let firstCount = descendants(view).reduce(view.constraints.count) { $0 + $1.constraints.count }
        view.layoutSubviews()
        let secondCount = descendants(view).reduce(view.constraints.count) { $0 + $1.constraints.count }
        XCTAssertEqual(secondCount, firstCount)
        let warningLabels = descendants(view).compactMap { $0 as? UILabel }
            .filter { $0.text?.hasPrefix("Long warning.") == true }
        XCTAssertEqual(warningLabels.count, 1)
    }
}

private extension SheetAlertLayoutCoverageTests {
    func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    func model(
        actions: [SheetAlertPresentableAction],
        axis: NSLayoutConstraint.Axis = .vertical,
        message: String? = "Details"
    ) -> SheetAlertPresentableViewModel {
        SheetAlertPresentableViewModel(
            title: "Title",
            message: message,
            actions: actions,
            closeAction: "Dismiss",
            actionAxis: axis
        )
    }
}
