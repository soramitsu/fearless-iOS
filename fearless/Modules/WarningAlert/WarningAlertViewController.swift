import UIKit

final class WarningAlertViewController: UIViewController, ViewHolder {
    typealias RootViewType = WarningAlertViewLayout

    private let adaptiveLayout = AdaptiveSheetLayout()
    /// Set once the alert is placed by `adaptiveLayout` in a foldable's large window rather than by the iPhone
    /// animator's constraints; it then follows the window as it folds.
    private var placesPhoneAlert = false
    private let presenter: WarningAlertPresenterProtocol

    init(presenter: WarningAlertPresenterProtocol) {
        self.presenter = presenter
        super.init(nibName: nil, bundle: nil)

        modalPresentationStyle = .custom
        transitioningDelegate = self
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = WarningAlertViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        presenter.didLoad(view: self)

        view.translatesAutoresizingMaskIntoConstraints = false

        rootView.closeButton.addTarget(
            self,
            action: #selector(closeButtonClicked),
            for: .touchUpInside
        )

        rootView.actionButton.addTarget(
            self,
            action: #selector(actionButtonClicked),
            for: .touchUpInside
        )
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // iPhone keeps the constraints its presentation animator installs.
        guard let container = view.superview else { return }
        let traits = container.traitCollection
        if traits.userInterfaceIdiom != .pad, !placesPhoneAlert, AdaptiveLayout.isRegularWidth(traits) {
            placesPhoneAlert = true
            WarningAlertPresentAnimator.unpinBottomSheet(view, in: container)
        }
        if traits.userInterfaceIdiom == .pad || placesPhoneAlert {
            adaptiveLayout.apply(to: view, in: container, fold: AdaptiveLayout.fold(in: container))
        }
    }

    @objc private func actionButtonClicked() {
        presenter.didTapActionButton()
    }

    @objc private func closeButtonClicked() {
        presenter.didTapCloseButton()
    }
}

extension WarningAlertViewController: WarningAlertViewProtocol {
    func didReceive(config: WarningAlertConfig) {
        rootView.bind(viewModel: config)
    }
}

extension WarningAlertViewController: UIViewControllerTransitioningDelegate {
    func animationController(
        forPresented _: UIViewController,
        presenting _: UIViewController,
        source _: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        WarningAlertPresentAnimator(layout: adaptiveLayout)
    }

    func animationController(forDismissed _: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        WarningAlertDismissAnimator()
    }
}
