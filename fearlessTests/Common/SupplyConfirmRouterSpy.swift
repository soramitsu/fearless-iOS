import SSFModels
@testable import fearless

final class SupplyConfirmRouterSpy: LiquidityPoolSupplyConfirmRouterInput {
    var alerts: [SheetAlertPresentableViewModel] = []
    var completions: [String] = []
    var observedHashes: [String] = []
    var dismissals = 0
    func complete(on _: ControllerBackedProtocol?, title: String, chainAsset _: ChainAsset) {
        completions.append(title)
    }

    func presentInfo(message: String?, title: String, from _: ControllerBackedProtocol?) {
        alerts.append(SheetAlertPresentableViewModel(
            title: title,
            message: message,
            actions: [],
            isInfo: true,
            closeAction: nil
        ))
    }

    func dismiss(view _: ControllerBackedProtocol?) { dismissals += 1 }
    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alerts.append(viewModel)
    }

    func present(
        message: String?,
        title: String,
        closeAction: String?,
        from _: ControllerBackedProtocol?,
        actions: [SheetAlertPresentableAction]
    ) {
        alerts.append(SheetAlertPresentableViewModel(
            title: title,
            message: message,
            actions: actions,
            closeAction: closeAction
        ))
    }
}
