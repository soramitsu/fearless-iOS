import UIKit
import SoraUI

final class FearlessWindow: UIWindow {
    private enum Constants {
        static let statusHeight: CGFloat = 9.0
        static let appearanceAnimationDuration: TimeInterval = 0.2
        static let changeAnimationDuration: TimeInterval = 0.2
        static let dismissAnimationDuration: TimeInterval = 0.2
        static let autoDismissDelay: TimeInterval = 2.0
    }

    private var statusView: ApplicationStatusView?
    private lazy var statusViewBottomInset: CGFloat = {
        var bottomInset: CGFloat = UIConstants.statusViewHeight
        // The iPad sidebar tabs can hide the tab bar; iPhone keeps its custom bar here.
        if let tabBarController = rootViewController as? MainTabBarViewController,
           !(tabBarController.usesAdaptiveTabs && tabBarController.tabBar.isHidden) {
            bottomInset += tabBarController.tabBar.frame.height
        }
        return bottomInset
    }()

    /// The view the user last started touching. iPad popovers anchor to it so an
    /// action sheet opens next to the control that requested it.
    private(set) weak var lastTouchedView: UIView?

    /// The hinge's posture on a foldable iPhone (iOS 27.1 and later); unknown on every other device. A change lays
    /// the whole window out again, since half-opening need not change its size.
    var hingePosture: AdaptiveHingePosture = .unknown {
        didSet {
            if hingePosture != oldValue {
                setNeedsLayoutThroughout()
            }
        }
    }

    /// The division regions the system reserves in a view, in its coordinates. Tests inject their own.
    var divisionRegions: (UIView) -> [AdaptiveFoldRegion] = FearlessWindow.systemDivisionRegions

    private var observesHinge = false

    override func layoutSubviews() {
        observeHingeIfNeeded()
        updateLargePhoneWindowTrait()
        super.layoutSubviews()

        // Navigation and tab containers center their own screens; a plain root
        // screen such as the PIN pad is centered here.
        if let root = rootViewController, !(root is UINavigationController), !(root is UITabBarController) {
            root.applyAdaptiveContentColumn(
                containerWidth: bounds.width,
                containerSafeArea: safeAreaInsets,
                traits: traitCollection,
                fold: traitCollection.isLargePhoneWindow ? fold(in: self) : nil
            )
        }
    }

    /// The fold dividing `view` now: an active division region while the hinge is half open.
    func fold(in view: UIView) -> AdaptiveFold? {
        guard AdaptiveFold.mayDivide(posture: hingePosture) else {
            return nil
        }
        return AdaptiveFold.dividing(view.bounds, regions: divisionRegions(view), posture: hingePosture)
    }

    static func systemDivisionRegions(in view: UIView) -> [AdaptiveFoldRegion] {
        guard #available(iOS 27.1, *) else {
            return []
        }
        return view.reservedRegions(kind: .division, options: .includeInactive).map {
            AdaptiveFoldRegion(frame: $0.frame, isActive: $0.isActive)
        }
    }

    private func observeHingeIfNeeded() {
        guard !observesHinge else {
            return
        }
        observesHinge = true
        if #available(iOS 27.1, *) {
            addInteraction(UIHingeInteraction { [weak self] _, update in
                self?.hingePosture = AdaptiveHingePosture(update.hinge?.status)
            })
        }
    }

    private func setNeedsLayoutThroughout() {
        var views: [UIView] = [self]
        while let view = views.popLast() {
            view.setNeedsLayout()
            views.append(contentsOf: view.subviews)
        }
    }

    /// Publishes whether this window is a large phone window, from its own size, for everything in it. A foldable's
    /// window crosses that size when it moves between its screens; the scene then reads its orientations again.
    private func updateLargePhoneWindowTrait() {
        guard #available(iOS 17.0, *) else {
            return
        }
        let isLarge = AdaptiveLayout.isLargePhoneWindow(size: bounds.size, idiom: traitCollection.userInterfaceIdiom)
        guard traitCollection.isLargePhoneWindow != isLarge else {
            return
        }
        traitOverrides[LargePhoneWindowTrait.self] = isLarge
        updateTraitsIfNeeded()
        rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    override func sendEvent(_ event: UIEvent) {
        if event.type == .touches,
           let touch = event.allTouches?.first(where: { $0.phase == .began }),
           let view = touch.view {
            lastTouchedView = view
        }

        super.sendEvent(event)
    }

    override func addSubview(_ view: UIView) {
        super.addSubview(view)

        bringStatusToFront()
    }

    override func bringSubviewToFront(_ view: UIView) {
        super.bringSubviewToFront(view)

        bringStatusToFront()
    }

    private func bringStatusToFront() {
        if let view = subviews.first(where: { $0 is ApplicationStatusView }) {
            super.bringSubviewToFront(view)
        }
    }

    private func prepareStatusView() -> ApplicationStatusView {
        let statusView = ApplicationStatusView()
        addSubview(statusView)
        statusView.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(UIConstants.horizontalInset)
            make.top.equalTo(safeAreaLayoutGuide.snp.bottom).offset(statusViewBottomInset)
        }
        layoutIfNeeded()

        return statusView
    }

    private func changeStatus(with viewModel: ApplicationStatusAlertEvent, animated: Bool) {
        guard let statusView = statusView else {
            return
        }

        let closure = {
            statusView.bind(viewModel: viewModel)
        }

        if animated {
            BlockViewAnimator(duration: Constants.changeAnimationDuration).animate(
                block: closure,
                completionBlock: nil
            )
        } else {
            closure()
        }
    }
}

extension FearlessWindow: ApplicationStatusPresentable {
    func presentStatus(with viewModel: ApplicationStatusAlertEvent, animated: Bool) {
        if statusView != nil {
            changeStatus(with: viewModel, animated: animated)
            return
        }

        let statusView = prepareStatusView()
        statusView.bind(viewModel: viewModel)

        self.statusView = statusView
        addSubview(statusView)

        if animated {
            BlockViewAnimator(duration: Constants.appearanceAnimationDuration).animate(block: { [weak self] in
                guard let strongSelf = self else { return }
                statusView.snp.updateConstraints { make in
                    make.top.equalTo(strongSelf.safeAreaLayoutGuide.snp.bottom).inset(strongSelf.statusViewBottomInset)
                }
                strongSelf.layoutIfNeeded()
            }, completionBlock: nil)
        } else {
            layoutIfNeeded()
        }

        if viewModel.autoDismissing {
            DispatchQueue.main.asyncAfter(deadline: .now() + Constants.autoDismissDelay) {
                self.dismissStatus(with: nil, animated: true)
            }
        }
    }

    func dismissStatus(with viewModel: ApplicationStatusAlertEvent?, animated: Bool) {
        guard let statusView = statusView else {
            return
        }

        var animationDelay: TimeInterval = 0.0

        if let viewModel = viewModel {
            changeStatus(with: viewModel, animated: animated)

            if animated {
                animationDelay = Constants.changeAnimationDuration
            }
        }

        self.statusView = nil

        if animated {
            BlockViewAnimator(
                duration: Constants.dismissAnimationDuration,
                delay: 2 * animationDelay
            ).animate(block: { [weak self] in
                guard let strongSelf = self else { return }
                statusView.snp.updateConstraints { make in
                    make.top.equalTo(strongSelf.safeAreaLayoutGuide.snp.bottom).offset(strongSelf.statusViewBottomInset)
                }
                strongSelf.layoutIfNeeded()
            }, completionBlock: { _ in
                statusView.removeFromSuperview()
            })

        } else {
            statusView.removeFromSuperview()
        }
    }
}
