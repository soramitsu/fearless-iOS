import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class RebondConfirmationPresentationFixture {
    let data = RebondConfirmationFixture()
    let view = RebondConfirmationPresentationView()
    let input = RebondConfirmationPresentationInput()
    let router = RebondConfirmationPresentationRouter()
    let state: StakingRebondConfirmationRelaychainViewModelState
    let factory: StakingRebondConfirmationRelaychainViewModelFactory
    let presenter: StakingRebondConfirmationPresenter

    init() throws {
        state = try data.relay()
        let balance = BalanceViewModelFactory(targetAssetInfo: data.data.asset.asset.displayInfo, selectedMetaAccount: data.data.wallet)
        factory = StakingRebondConfirmationRelaychainViewModelFactory(balanceViewModelFactory: balance, chainAsset: data.data.asset, iconGenerator: ValidatorInfoIconProbe())
        presenter = StakingRebondConfirmationPresenter(
            interactor: input, wireframe: router, confirmViewModelFactory: factory,
            dataValidatingFactory: data.data.validation.factory, chainAsset: data.data.asset,
            viewModelState: state, wallet: data.data.wallet, submissionAuthorizer: CovHSendConfirmAuthorizer()
        )
        view.localizationManager = try XCTUnwrap(LocalizationManager(localization: "en"))
        presenter.view = view
        presenter.setup()
    }

    func ready() {
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125)))
        state.didReceiveAccountInfo(result: .success(data.data.account()))
    }
}

final class RebondConfirmationPresentationInput: StakingRebondConfirmationInteractorInputProtocol {
    var setups = 0
    var fees: [(closure: ExtrinsicBuilderClosure?, identity: String?)] = []
    var submissions: [ExtrinsicBuilderClosure?] = []
    func setup() {
        setups += 1
    }

    func estimateFee(builderClosure: ExtrinsicBuilderClosure?, reuseIdentifier: String?) {
        fees.append((builderClosure, reuseIdentifier))
    }

    func submit(builderClosure: ExtrinsicBuilderClosure?) {
        submissions.append(builderClosure)
    }
}

final class RebondConfirmationPresentationView: UIViewController, StakingRebondConfirmationViewProtocol {
    var presentedControllers: [UIViewController] = []
    override func present(_ controller: UIViewController, animated _: Bool, completion: (() -> Void)? = nil) {
        presentedControllers.append(controller)
        completion?()
    }

    var confirmations: [StakingRebondConfirmationViewModel] = []
    var assets: [AssetBalanceViewModelProtocol] = []
    var fees: [BalanceViewModelProtocol?] = []
    var starts = 0
    var stops = 0
    func didReceiveConfirmation(viewModel: StakingRebondConfirmationViewModel) {
        confirmations.append(viewModel)
    }

    func didReceiveAsset(viewModel: LocalizableResource<AssetBalanceViewModelProtocol>) {
        assets.append(viewModel.value(for: Locale(identifier: "en_US")))
    }

    func didReceiveFee(viewModel: LocalizableResource<BalanceViewModelProtocol>?) {
        fees.append(viewModel?.value(for: Locale(identifier: "en_US")))
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
    }

    func applyLocalization() {}
}

final class RebondConfirmationPresentationRouter: StakingRebondConfirmationWireframeProtocol {
    var completedViews: [StakingRebondConfirmationViewProtocol?] = []
    var failures = 0
    func complete(from view: StakingRebondConfirmationViewProtocol?) {
        completedViews.append(view)
    }

    func presentExtrinsicFailed(from _: ControllerBackedProtocol, locale _: Locale?) {
        failures += 1
    }
}

final class RebondConfirmationScreenPresenter: StakingRebondConfirmationPresenterProtocol {
    var events: [String] = []
    func setup() {
        events.append("setup")
    }

    func confirm() {
        events.append("confirm")
    }

    func selectAccount() {
        events.append("account")
    }
}
