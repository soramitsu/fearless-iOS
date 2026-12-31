import SoraFoundation
import SSFModels
import UIKit
@testable import fearless

final class RewardDestSetupView: UIViewController, StakingRewardDestSetupViewProtocol {
    var fees: [LocalizableResource<BalanceViewModelProtocol>?] = []
    var rewards: [ChangeRewardDestinationViewModel?] = []
    func didReceiveFee(viewModel: LocalizableResource<BalanceViewModelProtocol>?) { fees.append(viewModel) }
    func didReceiveRewardDestination(viewModel: ChangeRewardDestinationViewModel?) { rewards.append(viewModel) }
    func applyLocalization() {}
}

final class RewardDestSetupInput: StakingRewardDestSetupInteractorInputProtocol {
    var setups = 0
    var fetches = 0
    var estimates: [RewardDestination<String>] = []
    func setup() { setups += 1 }
    func estimateFee(rewardDestination: RewardDestination<String>) { estimates.append(rewardDestination) }
    func fetchPayoutAccounts() { fetches += 1 }
}

final class RewardDestSetupRouter: StakingRewardDestSetupWireframeProtocol {
    struct Route {
        let destination: RewardDestination<fearless.ChainAccountResponse>
        let asset: AssetModel
        let chain: ChainModel
        let wallet: fearless.MetaAccountModel
        let view: StakingRewardDestSetupViewProtocol?
    }

    var routes: [Route] = []
    var accounts: [fearless.ChainAccountResponse] = []
    var selected: fearless.ChainAccountResponse?
    var context: AnyObject?
    weak var picker: ModalPickerViewControllerDelegate?
    var urls: [URL] = []

    func proceed(
        view: StakingRewardDestSetupViewProtocol?,
        rewardDestination: RewardDestination<fearless.ChainAccountResponse>,
        asset: AssetModel,
        chain: ChainModel,
        selectedAccount: fearless.MetaAccountModel
    ) {
        routes
            .append(Route(
                destination: rewardDestination,
                asset: asset,
                chain: chain,
                wallet: selectedAccount,
                view: view
            ))
    }

    // swiftlint:disable:next function_parameter_count
    func presentAccountSelection(
        _ accounts: [fearless.ChainAccountResponse],
        selectedAccountItem: fearless.ChainAccountResponse?,
        title _: LocalizableResource<String>,
        delegate: ModalPickerViewControllerDelegate,
        from _: ControllerBackedProtocol?,
        context: AnyObject?
    ) {
        self.accounts = accounts; selected = selectedAccountItem; picker = delegate; self.context = context
    }

    func showWeb(url: URL, from _: ControllerBackedProtocol, style _: WebPresentableStyle) { urls.append(url) }
}

final class RewardDestSetupModels: ChangeRewardDestinationViewModelFactoryProtocol {
    struct Input {
        let original: RewardDestination<String>
        let selected: RewardDestination<fearless.ChainAccountResponse>?
        let bonded: Decimal
        let nomination: Nomination?
        let price: PriceData?
    }

    let real: ChangeRewardDestinationViewModelFactory
    var inputs: [Input] = []
    init(real: ChangeRewardDestinationViewModelFactory) { self.real = real }
    // swiftlint:disable:next function_parameter_count
    func createViewModel(
        from originalRewardDestination: RewardDestination<String>,
        selectedRewardDestination: RewardDestination<fearless.ChainAccountResponse>?,
        bondedAmount: Decimal,
        calculator: RewardCalculatorEngineProtocol,
        nomination: Nomination?,
        priceData: PriceData?
    )
        -> ChangeRewardDestinationViewModel? {
        inputs.append(Input(
            original: originalRewardDestination,
            selected: selectedRewardDestination,
            bonded: bondedAmount,
            nomination: nomination,
            price: priceData
        ))
        return real.createViewModel(
            from: originalRewardDestination,
            selectedRewardDestination: selectedRewardDestination,
            bondedAmount: bondedAmount,
            calculator: calculator,
            nomination: nomination,
            priceData: priceData
        )
    }
}
