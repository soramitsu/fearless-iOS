import UIKit

class PinSetupWireframe: PinSetupWireframeProtocol {
    /// The wallet lands after an unlock: a crossfade while it settles from 1.06 to 1 (kit v3 launch, part 1).
    lazy var rootAnimator: RootControllerAnimationCoordinatorProtocol = FWLandingAnimationCoordinator()
    private let lockState: ApplicationLockState

    private let backupWallet: MetaAccountModel?

    init(lockState: ApplicationLockState = .shared, backupWallet: MetaAccountModel? = nil) {
        self.backupWallet = backupWallet
        self.lockState = lockState
    }

    func showMain(from view: PinSetupViewProtocol?) {
        let pinWindow = view?.controller.viewIfLoaded?.window
        let destination: UIViewController
        if let backupWallet {
            guard pinWindow != nil else { return }
            let backup = WalletBackupViewController(wallet: backupWallet)
            backup.onFinishSetup = finishBackup
            destination = UINavigationController(rootViewController: backup)
        } else {
            guard let main = mainController(in: pinWindow) else { return }
            destination = main
        }

        // The wallet goes into the PIN's own window, and only then may a re-lock that adopted this startup PIN end:
        // its unlock lets prompt windows return and take the key window.
        if let pinWindow {
            rootAnimator.animateTransition(to: destination, in: pinWindow)
        } else {
            rootAnimator.animateTransition(to: destination)
        }
        if let controller = view?.controller {
            lockState.unlock(from: controller)
        }
    }

    private func mainController(in window: UIWindow?) -> UIViewController? {
        MainTabBarViewFactory.createView(presentingWindow: window as? ApplicationStatusPresentable)?.controller
    }

    private func finishBackup(from backup: WalletBackupViewController) {
        guard let window = backup.viewIfLoaded?.window,
              window.rootViewController === backup.navigationController,
              !lockState.isLocked,
              let main = mainController(in: window) else { return }
        rootAnimator.animateTransition(to: main, in: window)
    }

    func showSignup(from _: PinSetupViewProtocol?) {
        guard let signupViewController = OnboardingMainViewFactory.createViewForOnboarding()?.controller else {
            return
        }

        rootAnimator.animateTransition(to: signupViewController)
    }
}
