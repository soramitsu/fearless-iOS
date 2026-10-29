import UIKit

class WarningAlertPresentAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let layout: AdaptiveSheetLayout

    init(layout: AdaptiveSheetLayout = AdaptiveSheetLayout()) {
        self.layout = layout
        super.init()
    }

    func transitionDuration(using _: UIViewControllerContextTransitioning?) -> TimeInterval {
        0.3
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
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
        UIView.animate(withDuration: transitionDuration(using: transitionContext)) {
            target.transform = .identity
            background.alpha = 1
        } completion: { _ in
            transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
        }
    }
}
