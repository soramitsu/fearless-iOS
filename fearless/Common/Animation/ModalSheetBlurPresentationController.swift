import UIKit
import SoraUI

final class ModalSheetBlurPresentationController: UIPresentationController {
    private let configuration: ModalSheetPresentationConfiguration
    private let shouldDissmissWhenTapOnBlurArea: Bool
    private let usesPreferredContentSize: Bool
    private let intrinsicLayout = AdaptiveSheetLayout()
    /// Set once a phone sheet is placed by `intrinsicLayout` rather than its animator's constraints.
    private var placesPhoneSheet = false

    var interactiveDismissal: UIPercentDrivenInteractiveTransition?
    private var initialTranslation: CGPoint = .zero

    var presenterDelegate: ModalPresenterDelegate? {
        (presentedViewController as? ModalPresenterDelegate) ??
            (presentedView as? ModalPresenterDelegate) ??
            (presentedViewController.view as? ModalPresenterDelegate)
    }

    var sheetPresenterDelegate: ModalSheetPresenterDelegate? {
        presenterDelegate as? ModalSheetPresenterDelegate
    }

    var inputView: ModalViewProtocol? {
        (presentedViewController as? ModalViewProtocol) ??
            (presentedView as? ModalViewProtocol) ??
            (presentedViewController.view as? ModalViewProtocol)
    }

    init(
        presentedViewController: UIViewController,
        presenting presentingViewController: UIViewController?,
        configuration: ModalSheetPresentationConfiguration,
        shouldDissmissWhenTapOnBlurArea: Bool = true,
        usesPreferredContentSize: Bool = false
    ) {
        self.configuration = configuration
        self.shouldDissmissWhenTapOnBlurArea = shouldDissmissWhenTapOnBlurArea
        self.usesPreferredContentSize = usesPreferredContentSize

        super.init(presentedViewController: presentedViewController, presenting: presentingViewController)

        if let modalInputView = inputView {
            modalInputView.presenter = self
        }
    }

    private func attachCancellationGestureOnBlur() {
        let blur = UIBlurEffect(style: .dark)
        let blurView = UIVisualEffectView(effect: blur)
        blurView.alpha = 0.975
        // Sun-lit redesign: the backdrop takes the deep navy of the palette.
        blurView.contentView.backgroundColor = FWSunlit.Palette.backgroundDeep.withAlphaComponent(0.35)
        blurView.tag = ModalSheetBlurPresentationAppearanceAnimator.UIVisualEffectViewFearlessTag
        blurView.frame = containerView?.bounds ?? .zero
        // iPad sheets stay up through rotation and window resizing.
        blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if shouldDissmissWhenTapOnBlurArea {
            let cancellationGesture = UITapGestureRecognizer(
                target: self,
                action: #selector(actionDidCancel(gesture:))
            )
            cancellationGesture.cancelsTouchesInView = false
            blurView.addGestureRecognizer(cancellationGesture)
        }

        containerView?.addSubview(blurView)
    }

    private func attachPanGesture() {
        if shouldDissmissWhenTapOnBlurArea {
            let panGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(didPan(sender:)))
            containerView?.addGestureRecognizer(panGestureRecognizer)
            panGestureRecognizer.delegate = self
        }
    }

    // MARK: Presentation overridings

    override func presentationTransitionWillBegin() {
        attachCancellationGestureOnBlur()
        attachPanGesture()
        if let sheet = presentedView {
            FWSheetRim.attach(to: sheet)
        }
        if let containerView = containerView {
            layoutPreferredContent(in: containerView)
        }

        animateBackgroundAlpha(fromValue: 0.0, toValue: 1)
    }

    override var frameOfPresentedViewInContainerView: CGRect {
        guard usesPreferredContentSize, let containerView = containerView else {
            return super.frameOfPresentedViewInContainerView
        }
        return preferredContentFrame(in: containerView)
    }

    override func containerViewWillLayoutSubviews() {
        super.containerViewWillLayoutSubviews()
        guard !presentedViewController.isBeingPresented, !presentedViewController.isBeingDismissed,
              let containerView = containerView else { return }
        layoutPreferredContent(in: containerView)
        presentedView.map(FWSheetRim.layout(in:))
    }

    override func presentationTransitionDidEnd(_ completed: Bool) {
        super.presentationTransitionDidEnd(completed)
        if completed {
            containerView?.alpha = 1
        }
        if completed, let containerView = containerView {
            layoutPreferredContent(in: containerView)
        }
    }

    override func dismissalTransitionDidEnd(_ completed: Bool) {
        if !completed {
            containerView?.alpha = 1
        }
    }

    override func preferredContentSizeDidChange(forChildContentContainer container: UIContentContainer) {
        super.preferredContentSizeDidChange(forChildContentContainer: container)
        containerView?.setNeedsLayout()
    }

    /// Table-based pickers have no intrinsic height. Recalculate their frame for
    /// rotation, split view and Stage Manager, leaving the table free to scroll.
    func layoutPreferredContent(in container: UIView) {
        guard let view = presentedViewController.view else { return }
        if !usesPreferredContentSize {
            // iPhone sheets keep the constraints their appearance animator installs, until a foldable's window
            // becomes large: from then on the sheet is a card there and a bottom sheet when it folds again.
            guard view.superview === container else { return }
            let traits = container.traitCollection
            if traits.userInterfaceIdiom != .pad, !placesPhoneSheet, AdaptiveLayout.isRegularWidth(traits) {
                placesPhoneSheet = true
                ModalSheetBlurPresentationAppearanceAnimator.unpinBottomSheet(view, in: container)
            }
            if traits.userInterfaceIdiom == .pad || placesPhoneSheet {
                let scrolls = (presentedViewController as? SheetAletViewController)?.scrollableContent == true
                intrinsicLayout.apply(
                    to: view, in: container, fillsHeight: scrolls, fold: AdaptiveLayout.fold(in: container)
                )
            }
            return
        }
        view.frame = preferredContentFrame(in: container)
        let isCard = AdaptiveLayout.isRegularWidth(container.traitCollection)
        view.layer.cornerRadius = isCard ? AdaptiveLayout.sheetCornerRadius : 0
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = isCard
    }

    private func preferredContentFrame(in container: UIView) -> CGRect {
        let safeFrame = container.bounds.inset(by: AdaptiveLayout.contentInsets(in: container))
        let preferredHeight = presentedViewController.preferredContentSize.height
        if AdaptiveLayout.isRegularWidth(container.traitCollection) {
            let width = AdaptiveLayout.sheetCardWidth(containerWidth: safeFrame.width)
            let availableHeight = max(0, safeFrame.height - 2 * AdaptiveLayout.sheetMargin)
            let height = min(preferredHeight > 0 ? preferredHeight : availableHeight, availableHeight)
            let fold = AdaptiveLayout.fold(in: container)
            if let frame = AdaptiveLayout.cardFrame(height: height, in: safeFrame, avoiding: fold) {
                return frame
            }
            return CGRect(
                x: safeFrame.midX - width / 2,
                y: safeFrame.midY - height / 2,
                width: width,
                height: height
            )
        }
        let frame = configuration.extendUnderSafeArea ? container.bounds : safeFrame
        let bottomInset = configuration.extendUnderSafeArea ? container.safeAreaInsets.bottom : 0
        let availableHeight = safeFrame.height + bottomInset
        let height = min(preferredHeight > 0 ? preferredHeight + bottomInset : availableHeight, availableHeight)
        return CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }

    override func dismissalTransitionWillBegin() {
        if
            let window = SceneWindowFinder.activeWindow(),
            let transitionView = window.subviews.first(
                where: { $0.tag == ModalSheetBlurPresentationAppearanceAnimator.UITransitionViewFearlessTag }
            ),
            let blurView = transitionView.subviews.first(
                where: { $0.tag == ModalSheetBlurPresentationAppearanceAnimator.UIVisualEffectViewFearlessTag }
            ) {
            blurView.alpha = 1
        }
        animateBackgroundAlpha(fromValue: 1.0, toValue: 0.0)
    }

    // MARK: Animation

    func animateBackgroundAlpha(fromValue: CGFloat, toValue: CGFloat) {
        containerView?.alpha = fromValue

        let animationBlock: (UIViewControllerTransitionCoordinatorContext) -> Void = { _ in
            self.containerView?.alpha = toValue
        }

        let coordinator = presentedViewController.transitionCoordinator
            ?? presentingViewController.transitionCoordinator
        if coordinator?.animate(alongsideTransition: animationBlock, completion: nil) != true {
            containerView?.alpha = toValue
        }
    }

    func dismiss(animated: Bool) {
        presentedViewController.dismiss(animated: animated, completion: nil)
    }

    // MARK: Action

    @objc private func actionDidCancel(gesture _: UITapGestureRecognizer) {
        guard let presenterDelegate = presenterDelegate else {
            dismiss(animated: true)
            return
        }

        if presenterDelegate.presenterShouldHide(self) {
            dismiss(animated: true)
            presenterDelegate.presenterDidHide(self)
        }
    }

    // MARK: Interactive dismissal

    @objc private func didPan(sender: Any?) {
        guard
            let panGestureRecognizer = sender as? UIPanGestureRecognizer,
            let view = panGestureRecognizer.view
        else { return }

        handlePan(from: panGestureRecognizer, on: view)
    }

    private func handlePan(from panGestureRecognizer: UIPanGestureRecognizer, on view: UIView) {
        let translation = panGestureRecognizer.translation(in: view)
        let velocity = panGestureRecognizer.velocity(in: view)

        switch panGestureRecognizer.state {
        case .began, .changed:
            if sheetPresenterDelegate?.presenterCanDrag(self) == false {
                return
            }
            if let interactiveDismissal = interactiveDismissal {
                let max = max(0.0, (translation.y - initialTranslation.y) / max(1.0, view.bounds.size.height))
                let progress = min(1.0, max)

                interactiveDismissal.update(progress)
            } else {
                if let presenterDelegate = presenterDelegate, !presenterDelegate.presenterShouldHide(self) {
                    break
                }

                interactiveDismissal = UIPercentDrivenInteractiveTransition()
                initialTranslation = translation
                presentedViewController.dismiss(animated: true)
            }
        case .cancelled, .ended:
            if let interactiveDismissal = interactiveDismissal {
                let thresholdReached = interactiveDismissal.percentComplete >= configuration.dismissPercentThreshold
                let shouldDismiss = (thresholdReached && velocity.y >= 0) ||
                    (velocity.y >= configuration.dismissVelocityThreshold && translation.y >= configuration.dismissMinimumOffset)
                stopPullToDismiss(finished: panGestureRecognizer.state != .cancelled && shouldDismiss)
            }
        default:
            break
        }
    }

    private func stopPullToDismiss(finished: Bool) {
        guard let interactiveDismissal = interactiveDismissal else {
            return
        }

        self.interactiveDismissal = nil

        if finished {
            interactiveDismissal.completionSpeed = configuration.dismissFinishSpeedFactor
            interactiveDismissal.finish()

            presenterDelegate?.presenterDidHide(self)
        } else {
            interactiveDismissal.completionSpeed = configuration.dismissCancelSpeedFactor
            interactiveDismissal.cancel()
        }
    }
}

extension ModalSheetBlurPresentationController: ModalPresenterProtocol {
    func hide(view _: ModalViewProtocol, animated: Bool) {
        guard interactiveDismissal == nil else {
            return
        }

        dismiss(animated: animated)
    }
}

extension ModalSheetBlurPresentationController: UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let scrollView = otherGestureRecognizer.view as? UIScrollView else {
            return true
        }

        if scrollView.isTracking {
            return false
        }

        return true
    }
}
