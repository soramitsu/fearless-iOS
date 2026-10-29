import UIKit
import XCTest
@testable import fearless

@MainActor
struct ContainerScreenFixture {
    let content: ContainerContentProbe
    let pane: ContainerPaneProbe
    let view: ContainerViewController

    init(height: CGFloat = 120, shadow: Bool = true) {
        content = ContainerContentProbe()
        content.preferredContentHeight = height
        pane = ContainerPaneProbe()
        view = ContainerViewController()
        view.content = content
        view.draggable = pane
        view.shouldInsertShadow = shadow
        view.loadViewIfNeeded()
        layout()
    }

    func layout() {
        view.view.frame = UIScreen.main.bounds
        view.view.setNeedsLayout()
        view.view.layoutIfNeeded()
    }

    var shadows: [UIView] {
        view.scrollView.subviews.filter {
            type(of: $0) == UIView.self && $0.backgroundColor == .black &&
                $0 !== content.contentView && $0 !== pane.draggableView
        }
    }

    func containerPan() throws -> UIPanGestureRecognizer {
        try XCTUnwrap(pane.view.gestureRecognizers?.compactMap { $0 as? UIPanGestureRecognizer }.first {
            $0.delegate === view
        })
    }

    func latestInsets(for state: DraggableState) throws -> UIEdgeInsets {
        try XCTUnwrap(pane.insetChanges.last { $0.state == state }?.insets)
    }
}
