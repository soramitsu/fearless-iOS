import Foundation
import SoraFoundation
import SSFModels
@testable import fearless

final class WalletDetailsRouteProbe: WalletDetailsWireframeProtocol {
    struct Menu {
        let items: [ChainAction]
        let chain: ChainModel
        let callback: ModalPickerSelectionCallback
    }

    struct Missing {
        let options: [MissingAccountOption]
        let model: UniqueChainModel
        let callback: (ChainModel) -> Void
    }

    struct Export {
        let flow: ExportFlow
        let options: [ExportOption]
    }

    var menus: [Menu] = []
    var missing: [Missing] = []
    var exports: [Export] = []
    var nodes: [ChainModel] = []
    var urls: [URL] = []
    var replacements: [([ReplaceChainOption], ModalPickerSelectionCallback)] = []
    var created: [UniqueChainModel] = []
    var imported: [UniqueChainModel] = []
    var dismissed: [ControllerBackedProtocol?] = []
    var errors: [Error] = []
    var handlesError = true
    var notifications = 0

    func dismiss(view: ControllerBackedProtocol?) { dismissed.append(view) }
    func presentActions(
        from _: ControllerBackedProtocol?,
        items: [ChainAction],
        chain: ChainModel,
        callback: @escaping ModalPickerSelectionCallback
    ) {
        menus.append(Menu(items: items, chain: chain, callback: callback))
    }

    func showExport(
        flow: ExportFlow,
        options: [ExportOption],
        locale _: Locale?,
        from _: ControllerBackedProtocol?
    ) {
        exports.append(Export(flow: flow, options: options))
    }

    func presentNodeSelection(from _: ControllerBackedProtocol?, chain: ChainModel) { nodes.append(chain) }
    func present(from _: ControllerBackedProtocol, url: URL) { urls.append(url) }
    func showUniqueChainSourceSelection(
        from _: ControllerBackedProtocol?,
        items: [ReplaceChainOption],
        callback: @escaping ModalPickerSelectionCallback
    ) {
        replacements.append((items, callback))
    }

    func showCreate(uniqueChainModel: UniqueChainModel, from _: ControllerBackedProtocol?) {
        created.append(uniqueChainModel)
    }

    func showImport(uniqueChainModel: UniqueChainModel, from _: ControllerBackedProtocol?) {
        imported.append(uniqueChainModel)
    }

    func presentAccountOptions(
        from _: ControllerBackedProtocol?,
        locale _: Locale?,
        options: [MissingAccountOption],
        uniqueChainModel: UniqueChainModel,
        skipBlock: @escaping (ChainModel) -> Void
    ) {
        missing.append(Missing(options: options, model: uniqueChainModel, callback: skipBlock))
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error)
        return handlesError
    }

    func present(viewModel _: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {}
    func presentStatus(with _: ApplicationStatusAlertEvent, animated _: Bool) { notifications += 1 }
}
