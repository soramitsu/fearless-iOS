import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BondMoreConfirmationPresentationFixture {
    let authorizer = CovHSendConfirmAuthorizer()
    let data = BondMoreConfirmationFixture()
    let view = BondMoreConfirmationPresentationView()
    let input = BondMoreConfirmationPresentationInput()
    let router = BondMoreConfirmationPresentationRouter()
    let state: StakingBondMoreConfirmationPoolViewModelState
    let presenter: StakingBondMoreConfirmationPresenter

    init(presentationChain: ChainModel? = nil) throws {
        state = data.pool()
        presenter = StakingBondMoreConfirmationPresenter(
            interactor: input, wireframe: router, confirmViewModelFactory: data.factory(.pool),
            balanceViewModelFactory: data.balanceFactory, viewModelState: state,
            dataValidatingFactory: data.data.validation.factory,
            chainAsset: ChainAsset(chain: presentationChain ?? data.data.asset.chain, asset: data.data.asset.asset),
            wallet: data.data.wallet, submissionAuthorizer: authorizer
        )
        view.localizationManager = try XCTUnwrap(LocalizationManager(localization: "en"))
        presenter.view = view; presenter.setup()
    }

    func ready() {
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125)))
        state.didReceiveAccountInfo(result: .success(data.data.account()))
    }

    /// The production review render is queued on DispatchQueue.main; cross that exact queue.
    func flush() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

final class BondMoreConfirmationPresentationInput: StakingBondMoreConfirmationInteractorInputProtocol {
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

final class BondMoreConfirmationPresentationView: UIViewController, StakingBondMoreConfirmationViewProtocol {
    var confirmations: [StakingBondMoreConfirmViewModel] = []
    var assets: [AssetBalanceViewModelProtocol] = []
    var fees: [BalanceViewModelProtocol?] = []
    var starts = 0
    var stops = 0
    var onStartLoading: (() -> Void)?
    var onStopLoading: (() -> Void)?
    var presentedControllers: [UIViewController] = []
    override func present(_ controller: UIViewController, animated _: Bool, completion: (() -> Void)? = nil) {
        presentedControllers.append(controller); completion?()
    }

    func didReceiveConfirmation(viewModel: StakingBondMoreConfirmViewModel) {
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
        onStartLoading?()
    }

    func didStopLoading() {
        stops += 1
        onStopLoading?()
    }

    func applyLocalization() {}
}

final class BondMoreConfirmationPresentationRouter: StakingBondMoreConfirmationWireframeProtocol {
    var completions: [(view: StakingBondMoreConfirmationViewProtocol, asset: ChainAsset, hash: String)] = []
    var failures: [ControllerBackedProtocol] = []
    var dismissals = 0
    func complete(from view: StakingBondMoreConfirmationViewProtocol, chainAsset: ChainAsset, extrinsicHash: String) {
        completions.append((view, chainAsset, extrinsicHash))
    }

    func presentExtrinsicFailed(from view: ControllerBackedProtocol, locale _: Locale?) {
        failures.append(view)
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }
}

final class BondMoreConfirmationScreenPresenter: StakingBondMoreConfirmationPresenterProtocol {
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
