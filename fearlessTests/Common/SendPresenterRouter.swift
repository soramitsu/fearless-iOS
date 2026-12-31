import SSFModels
@testable import fearless

final class SendPresenterRouter: SendRouterInput {
    func presentFormWarning(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alerts.append(viewModel)
    }
    func presentConfirm(from view: ControllerBackedProtocol?, wallet: fearless.MetaAccountModel, chainAsset: ChainAsset,
                        call: SendConfirmTransferCall, scamInfo: ScamInfo?, feeViewModel: BalanceViewModelProtocol?,
                        selection _: SelectedWalletAuthority.Lease?) {
        presentConfirm(from: view, wallet: wallet, chainAsset: chainAsset, call: call, scamInfo: scamInfo, feeViewModel: feeViewModel)
    }

    var confirmations: [SendConfirmTransferCall] = []
    var confirmationFees: [BalanceViewModelProtocol?] = []
    var scans = 0
    var histories = 0
    var dismissals = 0
    var assetSelections = 0
    var networkSelections = 0
    var selectedChain: String?
    var alerts: [SheetAlertPresentableViewModel] = []
    var errors: [Error] = []

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error)
        return true
    }

    // swiftlint:disable:next function_parameter_count
    func presentConfirm(
        from _: ControllerBackedProtocol?,
        wallet _: MetaAccountModel,
        chainAsset _: ChainAsset,
        call: SendConfirmTransferCall,
        scamInfo _: ScamInfo?,
        feeViewModel: BalanceViewModelProtocol?
    ) {
        confirmations.append(call)
        confirmationFees.append(feeViewModel)
    }

    func presentScan(from _: ControllerBackedProtocol?, moduleOutput _: ScanQRModuleOutput) {
        scans += 1
    }

    func presentHistory(
        from _: ControllerBackedProtocol?,
        wallet _: MetaAccountModel,
        chainAsset _: ChainAsset,
        moduleOutput _: ContactsModuleOutput
    ) {
        histories += 1
    }

    func showSelectNetwork(
        from _: ControllerBackedProtocol?,
        wallet _: MetaAccountModel,
        selectedChainId: ChainModel.Id?,
        chainModels _: [ChainModel]?,
        delegate _: SelectNetworkDelegate?
    ) {
        networkSelections += 1
        selectedChain = selectedChainId
    }

    func showSelectAsset(
        from _: ControllerBackedProtocol?,
        wallet _: MetaAccountModel,
        selectedAssetId _: AssetModel.Id?,
        chainAssets _: [ChainAsset]?,
        output _: SelectAssetModuleOutput
    ) {
        assetSelections += 1
    }

    func showManageAsset(from _: ControllerBackedProtocol?, wallet _: MetaAccountModel) {}
    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }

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
