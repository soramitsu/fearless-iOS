import UIKit

class WarningAlertPresentAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let layout: AdaptiveSheetLayout

    init(layout: AdaptiveSheetLayout = AdaptiveSheetLayout()) {
        self.layout = layout
        super.init()
    }

    /// Marks the iPhone bottom-sheet constraints, which a foldable's large window replaces with a card.
    static let bottomSheetConstraintLabel = "fearless.warningAlert.bottom"

    private let layout: AdaptiveSheetLayout

    init(layout: AdaptiveSheetLayout = AdaptiveSheetLayout()) {
        self.layout = layout
        super.init()
    }

    func transitionDuration(using _: UIViewControllerContextTransitioning?) -> TimeInterval {
        0.3
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        guard AdaptiveLayout.usesAdaptiveLayout(transitionContext.containerView.traitCollection) else {
            animateBottomSheet(using: transitionContext)
            return
        }
        guard let target = transitionContext.viewController(forKey: .to)?.view else { return }
        let container = transitionContext.containerView
        let background = UIView(frame: container.bounds)
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        background.backgroundColor = .black.withAlphaComponent(0.2)
        background.alpha = 0
        container.addSubview(background)
        container.addSubview(target)
        layout.apply(to: target, in: container)
        container.layoutIfNeeded()
        target.transform = CGAffineTransform(translationX: 0, y: container.bounds.height)
        let duration = transitionDuration(using: transitionContext)
        UIView.animate(
            withDuration: Constants.fadeDuration,
            delay: duration - Constants.fadeDuration,
            options: .curveLinear
        ) {
            background.alpha = 1
        }
        UIView.animate(withDuration: duration) {
            target.transform = .identity
        } completion: { _ in
            transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
        }
    }

    /// iPhone keeps its presentation: the alert and its backdrop rise with the container.
    private func animateBottomSheet(using transitionContext: UIViewControllerContextTransitioning) {
        guard let toViewController = transitionContext.viewController(forKey: .to),
              let fromViewController = transitionContext.viewController(forKey: .from) else { return }

        let containerView = transitionContext.containerView
        let screenBounds = UIScreen.main.bounds

        let dimBackgroundView = UIView(frame: screenBounds)
        dimBackgroundView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dimBackgroundView.backgroundColor = .black.withAlphaComponent(0.2)
        dimBackgroundView.alpha = 0.0

        containerView.addSubview(dimBackgroundView)
        var beginFrame = screenBounds
        beginFrame.origin.y = screenBounds.size.height
        containerView.frame = beginFrame

        containerView.insertSubview(toViewController.view, aboveSubview: fromViewController.view)

        containerView.addConstraint(Self.bottomSheetConstraint(NSLayoutConstraint(
            item: toViewController.view as Any,
            attribute: .centerX,
            relatedBy: .equal,
            toItem: containerView,
            attribute: .centerX,
            multiplier: 1,
            constant: 0
        )))

        containerView.addConstraint(Self.bottomSheetConstraint(NSLayoutConstraint(
            item: toViewController.view as Any,
            attribute: .bottom,
            relatedBy: .equal,
            toItem: containerView,
            attribute: .bottom,
            multiplier: 1,
            constant: 0
        )))

        containerView.addConstraint(Self.bottomSheetConstraint(NSLayoutConstraint(
            item: toViewController.view as Any,
            attribute: .width,
            relatedBy: .equal,
            toItem: containerView,
            attribute: .width,
            multiplier: 1,
            constant: 0
        )))

        UIView.animate(withDuration: Constants.fadeDuration, delay: transitionDuration(using: transitionContext) - Constants.fadeDuration, options: .curveLinear) {
            dimBackgroundView.alpha = 1
        } completion: { _ in
        }

        UIView.animate(withDuration: transitionDuration(using: transitionContext)) {
            target.transform = .identity
            background.alpha = 1
        } completion: { _ in
            transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
        }
    }

    private static func bottomSheetConstraint(_ constraint: NSLayoutConstraint) -> NSLayoutConstraint {
        constraint.identifier = bottomSheetConstraintLabel
        return constraint
    }

    /// Removes the iPhone bottom-sheet constraints from `view`, for a layout that places it itself.
    static func unpinBottomSheet(_ view: UIView, in containerView: UIView) {
        NSLayoutConstraint.deactivate(containerView.constraints.filter {
            $0.identifier == bottomSheetConstraintLabel && ($0.firstItem === view || $0.secondItem === view)
        })
    }
}
