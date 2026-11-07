import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BondMoreSetupPresentationFixture {
    let data = BondMoreSetupFixture()
    let view = BondMoreSetupPresentationView()
    let input = BondMoreSetupPresentationInput()
    let router = BondMoreSetupPresentationRouter()
    let state: StakingBondMorePoolViewModelState
    let presenter: StakingBondMorePresenter

    init() throws {
        state = data.pool()
        presenter = StakingBondMorePresenter(
            interactor: input, wireframe: router, balanceViewModelFactory: data.balanceFactory,
            viewModelFactory: data.factory(.pool), viewModelState: state,
            dataValidatingFactory: data.data.validation.factory, networkFeeViewModelFactory: NetworkFeeViewModelFactory(),
            chainAsset: data.data.asset, wallet: data.data.wallet
        )
        view.localizationManager = try XCTUnwrap(LocalizationManager(localization: "en"))
        presenter.view = view; presenter.setup()
    }

    func ready() {
        state.didReceiveAccountInfo(result: .success(data.data.account()))
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125)))
        state.didReceiveExistentialDeposit(result: .success(200))
        presenter.updateAmount(Decimal(1234) / 100)
    }

    /// Cross the exact main queue used by the production asset presentation.
    func flush() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

final class BondMoreSetupPresentationInput: StakingBondMoreInteractorInputProtocol {
    var setups = 0
    var fees: [(closure: ExtrinsicBuilderClosure?, identity: String?)] = []
    func setup() {
        setups += 1
    }

    func estimateFee(reuseIdentifier: String?, builderClosure: ExtrinsicBuilderClosure?) {
        fees.append((builderClosure, reuseIdentifier))
    }
}

final class BondMoreSetupPresentationView: UIViewController, StakingBondMoreViewProtocol {
    var inputs: [IAmountInputViewModel] = []
    var assets: [AssetBalanceViewModelProtocol] = []
    var fees: [NetworkFeeFooterViewModelProtocol?] = []
    var accounts: [AccountViewModel] = []
    var collators: [AccountViewModel] = []
    var hints: [String?] = []
    func didReceiveInput(viewModel: LocalizableResource<IAmountInputViewModel>) {
        inputs.append(viewModel.value(for: Locale(identifier: "en_US")))
    }

    func didReceiveAsset(viewModel: LocalizableResource<AssetBalanceViewModelProtocol>) {
        assets.append(viewModel.value(for: Locale(identifier: "en_US")))
    }

    func didReceiveFee(viewModel: LocalizableResource<NetworkFeeFooterViewModelProtocol>?) {
        fees.append(viewModel?.value(for: Locale(identifier: "en_US")))
    }

    func didReceiveAccount(viewModel: AccountViewModel) {
        accounts.append(viewModel)
    }

    func didReceiveCollator(viewModel: AccountViewModel) {
        collators.append(viewModel)
    }

    func didReceiveHints(viewModel: LocalizableResource<String>?) {
        hints.append(viewModel?.value(for: Locale(identifier: "en")))
    }

    func applyLocalization() {}
}

final class BondMoreSetupPresentationRouter: StakingBondMoreWireframeProtocol {
    var confirmations: [(view: ControllerBackedProtocol?, flow: StakingBondMoreConfirmationFlow, asset: ChainAsset, wallet: fearless.MetaAccountModel)] = []
    var dismissals = 0
    var insufficient: [ControllerBackedProtocol] = []
    func showConfirmation(from view: ControllerBackedProtocol?, flow: StakingBondMoreConfirmationFlow, chainAsset: ChainAsset, wallet: fearless.MetaAccountModel) {
        confirmations.append((view, flow, chainAsset, wallet))
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }

    func presentAmountTooHigh(from view: ControllerBackedProtocol, locale _: Locale?) {
        insufficient.append(view)
    }
}

final class BondMoreSetupScreenPresenter: StakingBondMorePresenterProtocol {
    var events: [String] = []
    var amounts: [Decimal] = []
    var percentages: [Float] = []
    func setup() {
        events.append("setup")
    }

    func handleContinueAction() {
        events.append("continue")
    }

    func updateAmount(_ newValue: Decimal) {
        amounts.append(newValue)
    }

    func selectAmountPercentage(_ percentage: Float) {
        percentages.append(percentage)
    }

    func didTapBackButton() {
        events.append("back")
    }
}
