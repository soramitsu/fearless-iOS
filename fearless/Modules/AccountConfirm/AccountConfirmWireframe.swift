import SoraKeystore
import UIKit

final class AccountConfirmWireframe: AccountConfirmWireframeProtocol {
    lazy var rootAnimator: RootControllerAnimationCoordinatorProtocol = RootControllerAnimationCoordinator()

    func proceed(from view: AccountConfirmViewProtocol?, flow: AccountConfirmFlow?) {
        switch flow {
        case .wallet, .none:
            showPin(from: view, backupWallet: nil)
        case .chain:
            guard let navigationController = view?.controller.navigationController else {
                return
            }

            MainTransitionHelper.transitToMainTabBarController(
                closing: navigationController,
                animated: true
            )
        }
    }

    func showPin(from view: AccountConfirmViewProtocol?, backupWallet: MetaAccountModel?) {
        guard let pin = PinViewFactory.createPinSetupView(
            keystore: Keychain(), backupWallet: backupWallet
        )?.controller else { return }
        if let window = view?.controller.viewIfLoaded?.window {
            rootAnimator.animateTransition(to: pin, in: window)
        } else {
            rootAnimator.animateTransition(to: pin)
        }
    }
}
