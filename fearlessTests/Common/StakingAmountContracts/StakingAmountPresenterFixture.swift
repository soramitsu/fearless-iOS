import BigInt
import SoraFoundation
import SSFModels
import SSFUtils
import UIKit
import XCTest
@testable import fearless

final class StakingAmountPresenterFixture {
    let data: StakingAmountStateFixture
    let view = StakingAmountPresenterView()
    let interactor = StakingAmountPresenterInput()
    let router = StakingAmountPresenterRouter()
    let logger = PoolManageLogger()
    let presenter: StakingAmountPresenter

    init(amount: Decimal? = 10, account: Data? = Data(repeating: 1, count: 32), setup: Bool = true) {
        data = StakingAmountStateFixture(amount: amount, account: account)
        let balance = BalanceViewModelFactory(targetAssetInfo: data.asset.assetDisplayInfo, selectedMetaAccount: data.wallet)
        let validators = StakingDataValidatingFactory(presentable: data.messages, balanceFactory: balance)
        validators.view = data.validationView
        presenter = StakingAmountPresenter(
            asset: data.asset.asset, chain: data.asset.chain, selectedAccount: data.wallet,
            rewardDestViewModelFactory: RewardDestinationViewModelFactory(
                balanceViewModelFactory: balance, iconGenerator: UniversalIconGenerator(), chainAsset: data.asset
            ), balanceViewModelFactory: balance, dataValidatingFactory: validators,
            applicationConfig: ApplicationConfig.shared, logger: logger,
            viewModelState: data.state, viewModelFactory: data.factory
        )
        presenter.view = view
        presenter.interactor = interactor
        presenter.wireframe = router
        if setup {
            presenter.setup()
        }
    }

    func balance(free: BigUInt = 10000, frozen: BigUInt = 0, reserved: BigUInt = 0) {
        presenter.didReceive(balance: AccountData(free: free, reserved: reserved, frozen: frozen))
    }

    func ready() {
        data.ready()
        balance()
    }

    static func destination(_ value: RewardDestination<fearless.ChainAccountResponse>) -> String {
        switch value {
        case .restake: return "restake"
        case let .payout(account): return account.accountId.base64EncodedString()
        }
    }
}

final class StakingAmountPresenterInput: StakingAmountInteractorInputProtocol {
    var setups = 0
    var feeClosures: [ExtrinsicBuilderClosure] = []
    var accountRequests = 0
    func setup() {
        setups += 1
    }

    func estimateFee(extrinsicBuilderClosure: @escaping ExtrinsicBuilderClosure) {
        feeClosures.append(extrinsicBuilderClosure)
    }

    func fetchAccounts() {
        accountRequests += 1
    }
}

final class StakingAmountPresenterView: UIViewController, StakingAmountViewProtocol {
    var models: [StakingAmountMainViewModel] = []
    var rewards: [RewardDestinationViewModelProtocol] = []
    var yourRewards: [YourRewardDestinationViewModel] = []
    var assets: [AssetBalanceViewModelProtocol] = []
    var inputs: [IAmountInputViewModel] = []
    var starts = 0
    var stops = 0
    var loading = false
    let locale = Locale(identifier: "en_US")
    func didReceive(viewModel: StakingAmountMainViewModel) {
        models.append(viewModel)
    }

    func didReceiveYourRewardDestination(viewModel: LocalizableResource<YourRewardDestinationViewModel>) {
        yourRewards.append(viewModel.value(for: locale))
    }

    func didReceiveRewardDestination(viewModel: LocalizableResource<RewardDestinationViewModelProtocol>) {
        rewards.append(viewModel.value(for: locale))
    }

    func didReceiveAsset(viewModel: LocalizableResource<AssetBalanceViewModelProtocol>) {
        assets.append(viewModel.value(for: locale))
    }

    func didReceiveFee(viewModel _: LocalizableResource<BalanceViewModelProtocol>?) {}
    func didReceiveInput(viewModel: LocalizableResource<IAmountInputViewModel>) {
        inputs.append(viewModel.value(for: locale))
    }

    func didStartLoading() {
        starts += 1; loading = true
    }

    func didStopLoading() {
        stops += 1; loading = false
    }

    func applyLocalization() {}
}

final class StakingAmountPresenterRouter: StakingAmountWireframeProtocol {
    var selections: [([fearless.ChainAccountResponse], fearless.ChainAccountResponse, AnyObject?)] = []
    var selectionDelegate: ModalPickerViewControllerDelegate?
    var reviews: [(InitiatedBonding, AssetModel, ChainModel, fearless.MetaAccountModel)] = []
    var closes = 0
    var urls: [URL] = []
    var errors: [Error] = []
    var handlesErrors = true
    var amountTooHigh = 0
    func presentAccountSelection(
        _ accounts: [fearless.ChainAccountResponse],
        selectedAccountItem: fearless.ChainAccountResponse,
        delegate: ModalPickerViewControllerDelegate,
        from _: StakingAmountViewProtocol?,
        context: AnyObject?
    ) {
        selections.append((accounts, selectedAccountItem, context)); selectionDelegate = delegate
    }

    func proceed(
        from _: StakingAmountViewProtocol?,
        state: InitiatedBonding,
        asset: AssetModel,
        chain: ChainModel,
        selectedAccount: fearless.MetaAccountModel
    ) {
        reviews.append((state, asset, chain, selectedAccount))
    }

    func close(view _: StakingAmountViewProtocol?) {
        closes += 1
    }

    func showWeb(url: URL, from _: ControllerBackedProtocol, style _: WebPresentableStyle) {
        urls.append(url)
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error); return handlesErrors
    }

    func presentAmountTooHigh(from _: ControllerBackedProtocol, locale _: Locale?) {
        amountTooHigh += 1
    }
}
