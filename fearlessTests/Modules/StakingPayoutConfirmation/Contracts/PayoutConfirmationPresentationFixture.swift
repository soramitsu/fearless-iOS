import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PayoutConfirmationPresentationFixture {
    let data = PayoutConfirmationFixture()
    let authorizer = CovHSendConfirmAuthorizer()
    let view = PayoutConfirmationPresentationView()
    let input = PayoutConfirmationPresentationInput()
    let router = PayoutConfirmationPresentationRouter()
    let state: StakingPayoutConfirmationPoolViewModelState
    let factory: StakingPayoutConfirmationPoolViewModelFactory
    let presenter: StakingPayoutConfirmationPresenter

    init(presentationChain: ChainModel? = nil) throws {
        state = data.pool(); factory = data.poolFactory()
        presenter = StakingPayoutConfirmationPresenter(
            balanceViewModelFactory: data.balanceFactory, payoutConfirmViewModelFactory: factory,
            dataValidatingFactory: data.data.validation.factory, chainAsset: ChainAsset(chain: presentationChain ?? data.data.asset.chain, asset: data.data.asset.asset),
            viewModelState: state, wallet: data.data.wallet, submissionAuthorizer: authorizer
        )
        presenter.interactor = input; presenter.wireframe = router
        view.localizationManager = try XCTUnwrap(LocalizationManager(localization: "en"))
        presenter.view = view; presenter.setup()
    }

    func ready() {
        state.didRecieve(account: data.data.validation.account(), rewardAmount: 10)
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125)))
        state.didReceiveAccountInfo(result: .success(data.data.account()))
    }
}

final class PayoutConfirmationPresentationInput: StakingPayoutConfirmationInteractorInputProtocol {
    var setups = 0
    var fees: [ExtrinsicBuilderClosure?] = []
    var submissions: [ExtrinsicBuilderClosure?] = []
    func setup() {
        setups += 1
    }

    func estimateFee(builderClosure: ExtrinsicBuilderClosure?) {
        fees.append(builderClosure)
    }

    func submitPayout(builderClosure: ExtrinsicBuilderClosure?) {
        submissions.append(builderClosure)
    }
}

final class PayoutConfirmationPresentationView: UIViewController, StakingPayoutConfirmationViewProtocol {
    var presentedControllers: [UIViewController] = []
    override func present(_ controller: UIViewController, animated _: Bool, completion: (() -> Void)? = nil) {
        presentedControllers.append(controller)
        completion?()
    }

    var rows: [[PayoutConfirmViewModel]] = []
    var single: [StakingPayoutConfirmationViewModel?] = []
    var fees: [BalanceViewModelProtocol?] = []
    var starts = 0
    var stops = 0
    var onStopLoading: (() -> Void)?
    func didRecieve(viewModel: [LocalizableResource<PayoutConfirmViewModel>]) {
        rows.append(viewModel.map { $0.value(for: Locale(identifier: "en_US")) })
    }

    func didReceive(feeViewModel: LocalizableResource<BalanceViewModelProtocol>?) {
        fees.append(feeViewModel?.value(for: Locale(identifier: "en_US")))
    }

    func didReceive(singleViewModel: StakingPayoutConfirmationViewModel?) {
        single.append(singleViewModel)
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
        onStopLoading?()
    }

    func applyLocalization() {}
}

final class PayoutConfirmationPresentationRouter: StakingPayoutConfirmationWireframeProtocol {
    var completed: [StakingPayoutConfirmationViewProtocol?] = []
    var errors: [Error] = []
    var errorViews: [ControllerBackedProtocol?] = []
    var handlesError = true
    var dismissals = 0
    func complete(from view: StakingPayoutConfirmationViewProtocol?) {
        completed.append(view)
    }

    func present(error: Error, from view: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error); errorViews.append(view); return handlesError
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }
}

final class PayoutConfirmationScreenPresenter: StakingPayoutConfirmationPresenterProtocol {
    var events: [String] = []
    var accounts: [AccountInfoViewModel] = []
    func setup() {
        events.append("setup")
    }

    func proceed() {
        events.append("proceed")
    }

    func didTapBackButton() {
        events.append("back")
    }

    func presentAccountOptions(for viewModel: AccountInfoViewModel) {
        accounts.append(viewModel)
    }
}
