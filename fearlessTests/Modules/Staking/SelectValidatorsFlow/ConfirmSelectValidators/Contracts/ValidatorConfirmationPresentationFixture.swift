import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ValidatorConfirmationPresentationFixture {
    let data = ValidatorConfirmationFixture()
    let view = ValidatorConfirmationPresentationView()
    let input = ValidatorConfirmationPresentationInput()
    let router = ValidatorConfirmationPresentationRouter()
    let handle: SelectConfirmHandle
    let authorizer = CovHSendConfirmAuthorizer()
    let presenter: SelectValidatorsConfirmPresenter

    init(_ mode: SelectConfirmStateFixture.Mode = .relayExisting, ready: Bool = true, presentationChain: ChainModel? = nil) throws {
        handle = try ready ? data.ready(mode) : data.data.handle(mode)
        presenter = SelectValidatorsConfirmPresenter(
            interactor: input, wireframe: router, viewModelFactory: data.factory(mode),
            viewModelState: handle.state, dataValidatingFactory: data.data.validation.factory,
            chainAsset: ChainAsset(chain: presentationChain ?? data.data.asset.chain, asset: data.data.asset.asset), wallet: data.data.wallet,
            submissionAuthorizer: authorizer
        )
        view.localizationManager = try XCTUnwrap(LocalizationManager(localization: "en"))
        presenter.view = view
        presenter.setup()
    }
}

final class ValidatorConfirmationPresentationInput: SelectValidatorsConfirmInteractorInputProtocol {
    var setups = 0
    var fees: [ExtrinsicBuilderClosure?] = []
    var submissions: [ExtrinsicBuilderClosure?] = []
    func setup() {
        setups += 1
    }

    func estimateFee(closure: ExtrinsicBuilderClosure?) {
        fees.append(closure)
    }

    func submitNomination(closure: ExtrinsicBuilderClosure?) {
        submissions.append(closure)
    }
}

final class ValidatorConfirmationPresentationView: UIViewController, SelectValidatorsConfirmViewProtocol {
    var confirmations: [SelectValidatorsConfirmViewModel] = []
    var assets: [AssetBalanceViewModelProtocol] = []
    var fees: [BalanceViewModelProtocol?] = []
    var hints: [[TitleIconViewModel]] = []
    var presentedControllers: [UIViewController] = []
    override func present(_ controller: UIViewController, animated _: Bool, completion: (() -> Void)? = nil) {
        presentedControllers.append(controller); completion?()
    }

    var starts = 0
    var stops = 0
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    func didReceive(confirmationViewModel: LocalizableResource<SelectValidatorsConfirmViewModel>) {
        confirmations.append(confirmationViewModel.value(for: Locale(identifier: "en_US")))
    }

    func didReceive(hintsViewModel: LocalizableResource<[TitleIconViewModel]>) {
        hints.append(hintsViewModel.value(for: Locale(identifier: "en_US")))
    }

    func didReceive(assetViewModel: LocalizableResource<AssetBalanceViewModelProtocol>) {
        assets.append(assetViewModel.value(for: Locale(identifier: "en_US")))
    }

    func didReceive(feeViewModel: LocalizableResource<BalanceViewModelProtocol>?) {
        fees.append(feeViewModel?.value(for: Locale(identifier: "en_US")))
    }

    func didStartLoading() {
        starts += 1; onStart?()
    }

    func didStopLoading() {
        stops += 1; onStop?()
    }

    func applyLocalization() {}
}

final class ValidatorConfirmationPresentationRouter: SelectValidatorsConfirmWireframeProtocol {
    var completions: [(ChainAsset, String, SelectValidatorsConfirmViewProtocol?)] = []
    var typedErrors: [String] = []
    var errors: [Error] = []
    func complete(chainAsset: ChainAsset, txHash: String, from view: SelectValidatorsConfirmViewProtocol?) {
        completions.append((chainAsset, txHash, view))
    }

    func presentAmountTooHigh(from _: ControllerBackedProtocol, locale _: Locale?) {
        typedErrors.append("balance")
    }

    func presentFeeNotReceived(from _: ControllerBackedProtocol, locale _: Locale?) {
        typedErrors.append("fee")
    }

    func presentMissingController(from _: ControllerBackedProtocol, address: AccountAddress, locale _: Locale?) {
        typedErrors.append("controller:" + address)
    }

    func presentExtrinsicFailed(from _: ControllerBackedProtocol, locale _: Locale?) {
        typedErrors.append("extrinsic")
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error); return true
    }

    func dismiss(view _: ControllerBackedProtocol?) {}
}
