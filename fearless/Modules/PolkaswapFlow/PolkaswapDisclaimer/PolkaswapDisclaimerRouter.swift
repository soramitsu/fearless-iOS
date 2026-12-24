import Foundation

final class PolkaswapDisclaimerRouter: PolkaswapDisclaimerRouterInput {
    func dismiss(view: ControllerBackedProtocol?, completion: @escaping () -> Void) {
        view?.controller.dismiss(animated: true, completion: completion)
    }
}
