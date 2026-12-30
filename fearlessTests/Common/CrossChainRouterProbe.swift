import Foundation
import SSFModels
import SSFXCM
@testable import fearless

final class CrossChainRouterProbe: CrossChainRouterInput {
    func showConfirmation(from _: ControllerBackedProtocol?, data: CrossChainConfirmationData) { confirmations.append(data) }

    var confirmations: [CrossChainConfirmationData] = []
    var assets: [ChainAsset]?
    var networks: [ChainModel]?
    var selectedAsset: String?
    var selectedNetwork: String?
    var selectedWallet: String?
    var alerts: [SheetAlertPresentableViewModel] = []
    var amountErrors = 0
    var dismissals = 0
    var scans = 0
    var histories: [ChainAsset] = []
    func presentAmountTooHigh(from _: ControllerBackedProtocol, locale _: Locale?) {
        amountErrors += 1
    }

    func showSelectNetwork(
        from _: ControllerBackedProtocol?,
        wallet _: MetaAccountModel,
        selectedChainId: ChainModel.Id?,
        chainModels: [ChainModel]?,
        contextTag _: Int? = nil,
        delegate _: SelectNetworkDelegate?
    ) {
        selectedNetwork = selectedChainId; networks = chainModels
    }

    func showSelectAsset(
        from _: ControllerBackedProtocol?,
        wallet _: MetaAccountModel,
        chainAssets: [ChainAsset]?,
        selectedAssetId: AssetModel.Id?,
        output _: SelectAssetModuleOutput
    ) {
        assets = chainAssets; selectedAsset = selectedAssetId
    }

    func showConfirmation(
        from _: ControllerBackedProtocol?,
        data: CrossChainConfirmationData,
        xcmServices _: XcmReadOnlyServices
    ) { confirmations.append(data) }
    func presentScan(from _: ControllerBackedProtocol?, moduleOutput _: ScanQRModuleOutput) { scans += 1 }
    func presentHistory(
        from _: ControllerBackedProtocol?,
        wallet _: MetaAccountModel,
        chainAsset: ChainAsset,
        moduleOutput _: ContactsModuleOutput
    ) { histories.append(chainAsset) }
    func showWalletManagment(
        selectedWalletId: MetaAccountId?,
        from _: ControllerBackedProtocol?,
        moduleOutput _: WalletsManagmentModuleOutput?
    ) { selectedWallet = selectedWalletId }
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
