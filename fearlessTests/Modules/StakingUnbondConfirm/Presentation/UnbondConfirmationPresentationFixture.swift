import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class UnbondConfirmationPresentationFixture {
    let data = UnbondConfirmationFixture()
    let view = UnbondConfirmationPresentationView()
    let input = UnbondConfirmationPresentationInput()
    let router = UnbondConfirmationPresentationRouter()
    let icons = ValidatorInfoIconProbe()
    let state: StakingUnbondConfirmPoolViewModelState
    let factory: StakingUnbondConfirmPoolViewModelFactory
    let authorizer = CovHSendConfirmAuthorizer()
    let presenter: StakingUnbondConfirmPresenter

    init(setup: Bool = true, presentationChain: ChainModel? = nil) throws {
        state = try data.pool(amount: Decimal(1234) / 100)
        factory = StakingUnbondConfirmPoolViewModelFactory(asset: data.data.asset.asset, iconGenerator: icons)
        presenter = StakingUnbondConfirmPresenter(
            interactor: input, wireframe: router, confirmViewModelFactory: factory,
            balanceViewModelFactory: BalanceViewModelFactory(targetAssetInfo: data.data.asset.asset.displayInfo, selectedMetaAccount: data.data.wallet),
            viewModelState: state, dataValidatingFactory: data.data.validation.factory,
            chainAsset: ChainAsset(chain: presentationChain ?? data.data.asset.chain, asset: data.data.asset.asset), wallet: data.data.wallet,
            submissionAuthorizer: authorizer
        )
        view.localizationManager = try XCTUnwrap(LocalizationManager(localization: "en"))
        presenter.view = view
        if setup {
            presenter.setup()
        }
    }

    func ready() {
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125)))
        state.didReceiveAccountInfo(result: .success(data.data.account()))
    }
}

final class UnbondConfirmationPresentationInput: StakingUnbondConfirmInteractorInputProtocol {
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

final class UnbondConfirmationPresentationView: UIViewController, StakingUnbondConfirmViewProtocol {
    var presentedControllers: [UIViewController] = []
    override func present(_ controller: UIViewController, animated _: Bool, completion: (() -> Void)? = nil) {
        presentedControllers.append(controller)
        completion?()
    }

    var confirmations: [StakingUnbondConfirmViewModel] = []
    var assets: [AssetBalanceViewModelProtocol] = []
    var fees: [BalanceViewModelProtocol?] = []
    var durations: [TitleWithSubtitleViewModel] = []
    var starts = 0
    var stops = 0
    func didReceiveConfirmation(viewModel: StakingUnbondConfirmViewModel) {
        confirmations.append(viewModel)
    }

    func didReceiveAsset(viewModel: LocalizableResource<AssetBalanceViewModelProtocol>) {
        assets.append(viewModel.value(for: Locale(identifier: "en_US")))
    }

    func didReceiveFee(viewModel: LocalizableResource<BalanceViewModelProtocol>?) {
        fees.append(viewModel?.value(for: Locale(identifier: "en_US")))
    }

    func didReceiveBonding(duration: LocalizableResource<TitleWithSubtitleViewModel>) {
        durations.append(duration.value(for: Locale(identifier: "en_US")))
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
    }

    func applyLocalization() {}
}

final class UnbondConfirmationPresentationRouter: StakingUnbondConfirmWireframeProtocol {
    var completions: [(hash: String, chain: String, asset: String)] = []
    var failures = 0
    var dismissals = 0
    func complete(on _: ControllerBackedProtocol?, hash: String, chainAsset: ChainAsset) {
        completions.append((hash, chainAsset.chain.chainId, chainAsset.asset.id))
    }

    func presentExtrinsicFailed(from _: ControllerBackedProtocol, locale _: Locale?) {
        failures += 1
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }
}
