import SSFModels
import SSFPools
@testable import fearless

final class LiquiditySupplyRouterSpy: LiquidityPoolSupplyRouterInput {
    var previews: [LiquidityPoolSupplyConfirmInputData] = []
    var alerts: [SheetAlertPresentableViewModel] = []
    var dismissals = 0

    // Required by LiquidityPoolSupplyRouterInput.
    // swiftlint:disable:next function_parameter_count
    func showSelectAsset(
        from _: ControllerBackedProtocol?,
        wallet _: MetaAccountModel,
        chainAssets _: [ChainAsset]?,
        selectedAssetId _: AssetModel.Id?,
        contextTag _: Int?,
        output _: SelectAssetModuleOutput
    ) {}

    // Required by LiquidityPoolSupplyRouterInput.
    // swiftlint:disable:next function_parameter_count
    func showConfirmation(
        chain _: ChainModel,
        wallet _: MetaAccountModel,
        liquidityPair _: LiquidityPair,
        inputData: LiquidityPoolSupplyConfirmInputData,
        didSubmitTransactionClosure _: @escaping (String) -> Void,
        from _: ControllerBackedProtocol?
    ) { previews.append(inputData) }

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
