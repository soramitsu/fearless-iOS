import SSFModels
@testable import fearless

final class PolkaswapPresenterRouter: PolkaswapAdjustmentRouterInput {
    struct Selection {
        let assets: [ChainAsset]?
        let selected: String?
        let tag: Int?
    }

    var selections: [Selection] = []
    var markets: [[LiquiditySourceType]] = []
    var selectedMarkets: [LiquiditySourceType] = []
    var slippages: [Float] = []
    var previews: [PolkaswapPreviewParams] = []
    var confirmation: PolkaswapPresenterConfirmation?
    var completions: [(() -> Void)?] = []
    var alerts: [SheetAlertPresentableViewModel] = []
    var dismissals = 0
    var disclaimers = 0

    func showSelectMarket(
        from _: ControllerBackedProtocol?, markets: [LiquiditySourceType],
        selectedMarket: LiquiditySourceType, slippadgeTolerance: Float,
        moduleOutput _: PolkaswapTransaktionSettingsModuleOutput
    ) {
        self.markets.append(markets)
        selectedMarkets.append(selectedMarket)
        slippages.append(slippadgeTolerance)
    }

    // Required by PolkaswapAdjustmentRouterInput.
    // swiftlint:disable:next function_parameter_count
    func showSelectAsset(
        from _: ControllerBackedProtocol?, wallet _: MetaAccountModel,
        chainAssets: [ChainAsset]?, selectedAssetId: AssetModel.Id?, contextTag: Int?,
        output _: SelectAssetModuleOutput
    ) {
        selections.append(Selection(assets: chainAssets, selected: selectedAssetId, tag: contextTag))
    }

    func showConfirmation(
        with params: PolkaswapPreviewParams, from _: ControllerBackedProtocol?, completeClosure: (() -> Void)?
    ) -> PolkaswapSwapConfirmationModuleInput? {
        previews.append(params)
        completions.append(completeClosure)
        let module = PolkaswapPresenterConfirmation()
        confirmation = module
        return module
    }

    func showDisclaimer(moduleOutput _: PolkaswapDisclaimerModuleOutput?, from _: ControllerBackedProtocol?) {
        disclaimers += 1
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }

    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alerts.append(viewModel)
    }

    func present(
        message: String?, title: String, closeAction: String?, from _: ControllerBackedProtocol?,
        actions: [SheetAlertPresentableAction]
    ) {
        alerts.append(SheetAlertPresentableViewModel(
            title: title, message: message, actions: actions, closeAction: closeAction
        ))
    }
}

final class PolkaswapPresenterConfirmation: PolkaswapSwapConfirmationModuleInput {
    var updates: [PolkaswapPreviewParams] = []
    func updateModule(with params: PolkaswapPreviewParams) {
        updates.append(params)
    }
}
