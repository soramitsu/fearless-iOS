typealias PolkaswapDisclaimerModuleCreationResult = (
    view: PolkaswapDisclaimerViewInput,
    input: PolkaswapDisclaimerModuleInput
)

protocol PolkaswapDisclaimerRouterInput: PresentDismissable, WebPresentable {
    func dismiss(view: ControllerBackedProtocol?, completion: @escaping () -> Void)
}

protocol PolkaswapDisclaimerModuleInput: AnyObject {}

protocol PolkaswapDisclaimerModuleOutput: AnyObject {
    /// Called once the disclaimer is accepted and off the screen, so the next screen can be shown.
    func disclaimerDidRead()
}
