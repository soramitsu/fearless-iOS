import Foundation
import SoraUI
import UIKit
import SnapKit

// swiftlint:disable type_name
final class ModalSheetBlurPresentationAppearanceAnimator: NSObject {
    static let UITransitionViewFearlessTag = 130_130
    static let UIVisualEffectViewFearlessTag = 013_013
    /// Marks the iPhone bottom-sheet constraints, which a foldable's large window replaces with a card.
    static let bottomSheetConstraintLabel = "fearless.sheet.bottom"

    private let animator: BlockViewAnimatorProtocol
    private let layout: (UIView) -> Void

    init(animator: BlockViewAnimatorProtocol, layout: @escaping (UIView) -> Void) {
        self.animator = animator
        self.layout = layout

        super.init()
    }
}

extension ModalSheetBlurPresentationAppearanceAnimator {
    /// The iPhone bottom sheet: full width, on the container's bottom edge, below the safe area's top.
    static func pinBottomSheet(_ view: UIView, in containerView: UIView, fillsHeight: Bool) {
        view.snp.makeConstraints { make in
            if fillsHeight {
                make.top.equalTo(containerView.safeAreaLayoutGuide.snp.top).labeled(bottomSheetConstraintLabel)
            } else {
                make.top.greaterThanOrEqualTo(containerView.safeAreaLayoutGuide.snp.top)
                    .labeled(bottomSheetConstraintLabel)
            }
            make.bottom.equalTo(containerView.snp.bottom).labeled(bottomSheetConstraintLabel)
            make.width.equalTo(containerView.snp.width).labeled(bottomSheetConstraintLabel)
        }
    }

    /// Removes the iPhone bottom-sheet constraints from `view`, for a layout that places it itself.
    static func unpinBottomSheet(_ view: UIView, in containerView: UIView) {
        let pins = containerView.constraints.filter {
            $0.identifier == bottomSheetConstraintLabel && ($0.firstItem === view || $0.secondItem === view)
        }
        NSLayoutConstraint.deactivate(pins)
    }
}

extension ModalSheetBlurPresentationAppearanceAnimator: UIViewControllerAnimatedTransitioning {
    func transitionDuration(using _: UIViewControllerContextTransitioning?) -> TimeInterval {
        animator.duration
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        guard
            let toViewController = transitionContext.viewController(forKey: .to),
            let fromViewController = transitionContext.viewController(forKey: .from)
        else {
            return
        }

        let containerView = transitionContext.containerView
        let animationBlock: () -> Void
        if AdaptiveLayout.usesAdaptiveLayout(containerView.traitCollection) {
            containerView.insertSubview(toViewController.view, aboveSubview: fromViewController.view)
            layout(containerView)
            containerView.layoutIfNeeded()
            toViewController.view.transform = CGAffineTransform(translationX: 0, y: containerView.bounds.height)
            animationBlock = {
                toViewController.view.transform = .identity
            }
        } else {
            // iPhone keeps its bottom sheet presentation.
            let presentationBounds = containerView.bounds

            var beginFrame = presentationBounds
            beginFrame.origin.y = presentationBounds.maxY
            toViewController.view.frame = beginFrame

            containerView.insertSubview(toViewController.view, aboveSubview: fromViewController.view)
            Self.pinBottomSheet(
                toViewController.view,
                in: containerView,
                fillsHeight: (toViewController as? SheetAletViewController)?.scrollableContent == true
            )
            toViewController.view.layoutIfNeeded()

            animationBlock = {
                toViewController.view.frame = presentationBounds
            }
        }

        let completionBlock: (Bool) -> Void = { finished in
            containerView.tag = Self.UITransitionViewFearlessTag
            transitionContext.completeTransition(finished)
        }

        animator.animate(block: animationBlock, completionBlock: completionBlock)
        UIView.animate(withDuration: 0.1, delay: 0.15) {
            if
                let window = SceneWindowFinder.activeWindow(),
                let transitionView = window.subviews.first(where: { $0.tag == Self.UITransitionViewFearlessTag }),
                let blurView = transitionView.subviews.first(where: { $0.tag == Self.UIVisualEffectViewFearlessTag }) {
                blurView.alpha = 0
            }
        }
    }
}
