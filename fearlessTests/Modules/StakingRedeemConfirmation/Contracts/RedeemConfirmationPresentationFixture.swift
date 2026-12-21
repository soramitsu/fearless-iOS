import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class RedeemConfirmationPresentationFixture {
    let data = RedeemConfirmationFixture()
    let view = RedeemConfirmationPresentationView()
    let input = RedeemConfirmationPresentationInput()
    let router = RedeemConfirmationPresentationRouter()
    let state: StakingRedeemConfirmationPoolViewModelState
    let factory: StakingRedeemConfirmationPoolViewModelFactory
    let presenter: StakingRedeemConfirmationPresenter

    init() throws {
        state = try data.pool()
        let balance = BalanceViewModelFactory(targetAssetInfo: data.data.asset.asset.displayInfo, selectedMetaAccount: data.data.wallet)
        factory = StakingRedeemConfirmationPoolViewModelFactory(asset: data.data.asset.asset, balanceViewModelFactory: balance, iconGenerator: ValidatorInfoIconProbe())
        presenter = StakingRedeemConfirmationPresenter(
            interactor: input, wireframe: router, confirmViewModelFactory: factory,
            balanceViewModelFactory: balance, viewModelState: state,
            dataValidatingFactory: data.data.validation.factory, chainAsset: data.data.asset, wallet: data.data.wallet, submissionAuthorizer: CovHSendConfirmAuthorizer()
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

final class RedeemConfirmationPresentationInput: StakingRedeemConfirmationInteractorInputProtocol {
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

final class RedeemConfirmationPresentationView: UIViewController, StakingRedeemConfirmationViewProtocol {
    var presentedControllers: [UIViewController] = []
    override func present(_ controller: UIViewController, animated _: Bool, completion: (() -> Void)? = nil) {
        presentedControllers.append(controller)
        completion?()
    }

    var confirmations: [StakingRedeemConfirmationViewModel] = []
    var assets: [AssetBalanceViewModelProtocol] = []
    var fees: [BalanceViewModelProtocol?] = []
    var hints: [[TitleIconViewModel]] = []
    var starts = 0
    var stops = 0
    func didReceiveConfirmation(viewModel: StakingRedeemConfirmationViewModel) {
        confirmations.append(viewModel)
    }

    func didReceiveAsset(viewModel: LocalizableResource<AssetBalanceViewModelProtocol>) {
        assets.append(viewModel.value(for: Locale(identifier: "en_US")))
    }

    func didReceiveFee(viewModel: LocalizableResource<BalanceViewModelProtocol>?) {
        fees.append(viewModel?.value(for: Locale(identifier: "en_US")))
    }

    func didReceiveHints(viewModel: LocalizableResource<[TitleIconViewModel]>) {
        hints.append(viewModel.value(for: Locale(identifier: "en_US")))
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
    }

    func applyLocalization() {}
}

final class RedeemConfirmationPresentationRouter: StakingRedeemConfirmationWireframeProtocol {
    var completedViews: [StakingRedeemConfirmationViewProtocol?] = []
    var failures = 0
    var dismissals = 0
    func complete(from view: StakingRedeemConfirmationViewProtocol?) {
        completedViews.append(view)
    }

    func presentExtrinsicFailed(from _: ControllerBackedProtocol, locale _: Locale?) {
        failures += 1
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }
}

final class RedeemConfirmationScreenPresenter: StakingRedeemConfirmationPresenterProtocol {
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

    func didTapBackButton() {
        events.append("back")
    }
}
