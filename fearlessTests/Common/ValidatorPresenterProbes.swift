import SoraFoundation
import SSFModels
import UIKit
@testable import fearless

final class ValidatorSearchViewProbe: UIViewController, ValidatorSearchViewProtocol {
    var model: ValidatorSearchViewModel?
    var reloads = 0
    var resets = 0
    var starts = 0
    var stops = 0
    var loading = false
    func didReload(_ viewModel: ValidatorSearchViewModel) {
        model = viewModel; reloads += 1
    }

    func didStartSearch() {
        starts += 1; loading = true
    }

    func didStopSearch() {
        stops += 1; loading = false
    }

    func didReset() {
        resets += 1; model = nil
    }

    func applyLocalization() {}
}

final class SelectedValidatorViewProbe: UIViewController, SelectedValidatorListViewProtocol {
    var models: [SelectedValidatorListViewModel] = []
    var removedIndices: [Int] = []
    func didReload(_ viewModel: SelectedValidatorListViewModel) {
        models.append(viewModel)
    }

    func didChangeViewModel(_ viewModel: SelectedValidatorListViewModel, byRemovingItemAt index: Int) {
        models.append(viewModel)
        removedIndices.append(index)
    }

    func applyLocalization() {}
}

final class ValidatorPresenterRouter: ValidatorSearchWireframeProtocol, SelectedValidatorListWireframeProtocol {
    var infos: [ValidatorPresenterRoute<ValidatorInfoFlow>] = []
    var confirmations: [ValidatorPresenterRoute<SelectValidatorsConfirmFlow>] = []
    var events: [String] = []
    var dismissals = 0
    var alerts: [SheetAlertPresentableViewModel] = []
    func present(
        flow: ValidatorInfoFlow,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        from _: ControllerBackedProtocol?
    ) {
        infos.append(.init(flow: flow, asset: chainAsset, wallet: wallet))
    }

    func proceed(
        from _: SelectedValidatorListViewProtocol?,
        flow: SelectValidatorsConfirmFlow,
        wallet: MetaAccountModel,
        chainAsset: ChainAsset
    ) {
        confirmations.append(.init(flow: flow, asset: chainAsset, wallet: wallet))
    }

    func close(_: ControllerBackedProtocol?) {
        events.append("close")
    }

    func dismiss(_: ControllerBackedProtocol?) {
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

final class SelectedValidatorRemovalProbe: SelectedValidatorListDelegate {
    var addresses: [String] = []
    var objectRemovals = 0
    func didRemove(validatorAddress: AccountAddress) {
        addresses.append(validatorAddress)
    }

    func didRemove(_ validator: SelectedValidatorInfo) {
        addresses.append(validator.address); objectRemovals += 1
    }
}

struct ValidatorPresenterRoute<Flow> {
    let flow: Flow
    let asset: ChainAsset
    let wallet: MetaAccountModel
}
