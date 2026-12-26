import SoraFoundation
import SSFModels
import UIKit
@testable import fearless

final class ChainAccountContractRouter: ChainAccountWireframeProtocol {
    struct Route { let kind: String; let asset: ChainAsset; let wallet: MetaAccountModel }
    var routes: [Route] = []
    var closes = 0
    var copied = 0
    var actions: [ChainAction] = []
    var actionCallbacks: [ModalPickerSelectionCallback] = []
    var replacementCallbacks: [ModalPickerSelectionCallback] = []
    struct Export {
        let address: String; let chain: ChainModel; let options: [ExportOption]; let wallet: MetaAccountModel
    }

    var exports: [Export] = []
    var nodes: [ChainModel] = []
    var created: [UniqueChainModel] = []
    var imported: [UniqueChainModel] = []
    var sheets: [SheetAlertPresentableViewModel] = []
    var selections: [(String?, [ChainModel]?)] = []
    var selectionDelegate: SelectNetworkDelegate?
    var purchases: [PurchaseAction] = []
    var errors: [Error] = []
    var tonSwapWallets: [String] = []
    func showTonSwap(from _: ControllerBackedProtocol?, wallet: MetaAccountModel) {
        tonSwapWallets.append(wallet.metaId)
    }

    func close(view _: ControllerBackedProtocol?) { closes += 1 }
    func showDetails(from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel) {
        routes.append(Route(kind: "details", asset: chainAsset, wallet: wallet))
    }

    func presentSendFlow(from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel) {
        routes.append(Route(kind: "send", asset: chainAsset, wallet: wallet))
    }

    func presentReceiveFlow(
        from _: ControllerBackedProtocol?,
        asset: AssetModel,
        chain: ChainModel,
        wallet: MetaAccountModel
    ) {
        routes.append(Route(kind: "receive", asset: ChainAsset(chain: chain, asset: asset), wallet: wallet))
    }

    func presentCrossChainFlow(from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel) {
        routes.append(Route(kind: "crossChain", asset: chainAsset, wallet: wallet))
    }

    func presentBuyFlow(
        from _: ControllerBackedProtocol?,
        items: [PurchaseAction],
        delegate _: ModalPickerViewControllerDelegate
    ) {
        purchases.append(contentsOf: items)
    }

    func presentPurchaseWebView(from _: ControllerBackedProtocol?, action: PurchaseAction) { purchases.append(action) }
    func presentChainActionsFlow(
        from _: ControllerBackedProtocol?,
        items: [ChainAction],
        chain _: ChainModel,
        callback: @escaping ModalPickerSelectionCallback
    ) {
        actions = items; actionCallbacks.append(callback)
    }

    func presentNodeSelection(from _: ControllerBackedProtocol?, chain: ChainModel) { nodes.append(chain) }
    func showExport(
        for address: String,
        chain: ChainModel,
        options: [ExportOption],
        locale _: Locale? = nil,
        wallet: MetaAccountModel,
        from _: ControllerBackedProtocol?
    ) {
        exports.append(Export(address: address, chain: chain, options: options, wallet: wallet))
    }

    func showUniqueChainSourceSelection(
        from _: ControllerBackedProtocol?,
        items _: [ReplaceChainOption],
        callback: @escaping ModalPickerSelectionCallback
    ) {
        replacementCallbacks.append(callback)
    }

    func showCreate(uniqueChainModel: UniqueChainModel, from _: ControllerBackedProtocol?) {
        created.append(uniqueChainModel)
    }

    func showImport(uniqueChainModel: UniqueChainModel, from _: ControllerBackedProtocol?) {
        imported.append(uniqueChainModel)
    }

    func showSelectNetwork(
        from _: ChainAccountViewProtocol?,
        wallet _: MetaAccountModel,
        selectedChainId: ChainModel.Id?,
        chainModels: [ChainModel]?,
        delegate: SelectNetworkDelegate?
    ) {
        selections.append((selectedChainId, chainModels)); selectionDelegate = delegate
    }

    func showPolkaswap(from _: ChainAccountViewProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel) {
        routes.append(Route(kind: "swap", asset: chainAsset, wallet: wallet))
    }

    func presentLockedInfo(from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel) {
        routes.append(Route(kind: "locked", asset: chainAsset, wallet: wallet))
    }

    func showClaimCrowdloanRewardsFlow(
        from _: ControllerBackedProtocol?,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel
    ) {
        routes.append(Route(kind: "claim", asset: chainAsset, wallet: wallet))
    }

    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        sheets.append(viewModel)
    }

    func presentStatus(with _: ApplicationStatusAlertEvent, animated _: Bool) { copied += 1 }
    func present(
        error: Error,
        from _: ControllerBackedProtocol?,
        locale _: Locale?
    ) -> Bool { errors.append(error); return true }
}
