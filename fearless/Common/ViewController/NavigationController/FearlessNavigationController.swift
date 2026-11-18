import UIKit

protocol HiddableBarWhenPushed: AnyObject {}

protocol NavigationDependable: AnyObject {
    var navigationControlling: NavigationControlling? { get set }
}

protocol NavigationControlling: AnyObject {
    var isNavigationBarHidden: Bool { get }

    func setNavigationBarHidden(_ hidden: Bool, animated: Bool)
}

class FearlessNavigationController: UINavigationController, UINavigationControllerDelegate {
    private var navigationBarUsesFoldPane = false

    override func viewDidLoad() {
        super.viewDidLoad()

        setup()
    }

    override var childForStatusBarStyle: UIViewController? {
        topViewController
    }

    private func setup() {
        delegate = self

        view.backgroundColor = R.color.colorBlack()

        navigationBar.tintColor = FearlessNavigationBarStyle.tintColor

        navigationBar.setBackgroundImage(UIImage(), for: UIBarMetrics.default)
        navigationBar.shadowImage = UIImage()
        navigationBar.backIndicatorImage = R.image.iconBack()
        navigationBar.backIndicatorTransitionMaskImage = R.image.iconBack()

        navigationBar.titleTextAttributes = FearlessNavigationBarStyle.titleAttributes
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        insertCloseButtonToRootIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        navigationBarUsesFoldPane = AdaptiveLayout.layoutHorizontalBar(
            navigationBar, in: view, wasUsingPane: navigationBarUsesFoldPane
        )

        // Rotation, split view and window resizing all lay the stack out again.
        viewControllers.forEach { applyContentColumn(to: $0) }
    }

    // MARK: UINavigationControllerDelegate

    func navigationController(
        _: UINavigationController,
        willShow viewController: UIViewController,
        animated: Bool
    ) {
        updateNavigationBarState(in: viewController, animated: animated)
        setupBackButtonItem(for: viewController)
        applyContentColumn(to: viewController)
    }

    // MARK: Private

    private func updateNavigationBarState(in viewController: UIViewController, animated _: Bool) {
        let isHidden = viewController as? HiddableBarWhenPushed != nil
        setNavigationBarHidden(isHidden, animated: false)

        if let navigationDependable = viewController as? NavigationDependable {
            navigationDependable.navigationControlling = self
        }
    }

    private func applyContentColumn(to viewController: UIViewController) {
        viewController.applyAdaptiveContentColumn(
            containerWidth: view.bounds.width,
            containerSafeArea: view.safeAreaInsets,
            traits: traitCollection,
            fold: AdaptiveLayout.fold(in: view)
        )
    }

    private func setupBackButtonItem(for viewController: UIViewController) {
        let backButtonItem = viewController.navigationItem.backBarButtonItem ?? UIBarButtonItem()
        backButtonItem.title = " "
        viewController.navigationItem.backBarButtonItem = backButtonItem
    }

    private func insertCloseButtonToRootIfNeeded() {
        if
            presentingViewController != nil,
            let rootViewController = viewControllers.first,
            rootViewController.navigationItem.leftBarButtonItem == nil {
            let closeButton = UIButton(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
            closeButton.setImage(R.image.iconClose(), for: .normal)
            closeButton.accessibilityLabel = NSLocalizedString("common.close", value: "Close", comment: "Navigation action")
            closeButton.addTarget(self, action: #selector(actionClose), for: .touchUpInside)
            rootViewController.navigationItem.leftBarButtonItem = UIBarButtonItem(customView: closeButton)
        }
    }

    @objc private func actionClose() {
        presentingViewController?.dismiss(animated: true, completion: nil)
    }
}

extension FearlessNavigationController: NavigationControlling, ControllerBackedProtocol {}

extension FearlessNavigationController {
    /// A flow presented on its own keeps horizontal bars like the tab bar behind it
    /// (`AdaptiveLayout.keepsHorizontalBars`); iPad keeps the system's choice.
    @available(iOS 27.1, *)
    override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
        AdaptiveLayout.keepsHorizontalBars(idiom: traitCollection.userInterfaceIdiom)
            ? .disabled : super.preferredVerticalBarBehavior
    }

    @available(iOS 27.1, *)
    override var childForPreferredVerticalBarBehavior: UIViewController? {
        AdaptiveLayout.keepsHorizontalBars(idiom: traitCollection.userInterfaceIdiom)
            ? nil : super.childForPreferredVerticalBarBehavior
    }
}
