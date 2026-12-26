import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PoolCreateContractFixture {
    let wallet = PoolCreateContractFixture.wallet("depositor", byte: 1)
    let asset = SendPresenterFixture.chainAsset(chainId: "pool-create-contract", symbol: "DOT", precision: 2)
    let input = PoolCreateContractInput()
    let router = PoolCreateContractRouter()
    let view = PoolCreateContractView()
    let validators = StakingValidatorFixture()
    let logger = HistoryInteractorLogger()
    let locale: LocalizationManager
    let balanceFactory: BalanceViewModelFactory
    let presenter: StakingPoolCreatePresenter
    let failure = NSError(domain: "pool-create-contract", code: 7)

    init(amount: Decimal? = nil, load: Bool = true) throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        balanceFactory = BalanceViewModelFactory(
            targetAssetInfo: asset.assetDisplayInfo,
            selectedMetaAccount: wallet
        )
        presenter = StakingPoolCreatePresenter(
            interactor: input, router: router, localizationManager: locale,
            balanceViewModelFactory: balanceFactory, viewModelFactory: StakingPoolCreateViewModelFactory(),
            dataValidatingFactory: validators.factory, logger: logger, wallet: wallet,
            chainAsset: asset, amount: amount
        )
        if load { presenter.didLoad(view: view) }
    }

    static func wallet(_ name: String, byte: UInt8) -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(
            metaId: "pool-create-\(name)", name: name, substrateAccountId: Data(repeating: byte, count: 32),
            substrateCryptoType: 0, substratePublicKey: Data(repeating: byte, count: 32),
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: true, favouriteChainIds: []
        )
    }

    func ready(amount: Decimal = 10, balance: BigUInt = 10000, fee: BigUInt? = 100) throws {
        presenter.didReceiveLastPoolId(17)
        presenter.didReceiveMinBond(500)
        presenter.didReceive(existentialDepositResult: .success(100))
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: balance)))
        presenter.updateAmount(amount)
        if let fee { presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: fee))) }
        try name("Pool name")
    }

    func name(_ value: String) throws {
        try XCTUnwrap(view.names.last).inputHandler.changeValue(to: value)
        presenter.nameTextFieldInputValueChanged()
    }

    func flush() {
        let done = XCTestExpectation(description: "pool create main delivery")
        DispatchQueue.main.async { done.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 2), .completed)
    }
}

final class PoolCreateContractInput: StakingPoolCreateInteractorInput {
    struct Estimate {
        let amount: BigUInt?
        let name: String
        let poolId: UInt32?
        let roles: StakingPoolRoles?
    }

    weak var output: StakingPoolCreateInteractorOutput?
    var setups = 0
    var estimates: [Estimate] = []
    func setup(with output: StakingPoolCreateInteractorOutput) { self.output = output
        setups += 1
    }

    func estimateFee(amount: BigUInt?, poolName: String, poolId: UInt32?, roles: StakingPoolRoles?) {
        estimates.append(Estimate(amount: amount, name: poolName, poolId: poolId, roles: roles))
    }
}

final class PoolCreateContractRouter: StakingPoolCreateRouterInput {
    var tags: [Int] = []
    var outputs: [WalletsManagmentModuleOutput?] = []
    var confirmations: [StakingPoolCreateData] = []
    var alerts: [SheetAlertPresentableViewModel] = []
    var dismissals = 0
    func showWalletManagment(
        contextTag: Int,
        from _: ControllerBackedProtocol?,
        moduleOutput: WalletsManagmentModuleOutput?
    ) {
        tags.append(contextTag)
        outputs.append(moduleOutput)
    }

    func showConfirm(from _: ControllerBackedProtocol?, with createData: StakingPoolCreateData) {
        confirmations.append(createData)
    }

    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alerts.append(viewModel)
    }

    func dismiss(view _: ControllerBackedProtocol?) { dismissals += 1 }
}

final class PoolCreateContractView: UIViewController, StakingPoolCreateViewInput {
    var assets: [AssetBalanceViewModelProtocol] = []
    var amounts: [IAmountInputViewModel] = []
    var fees: [BalanceViewModelProtocol?] = []
    var models: [StakingPoolCreateViewModel] = []
    var names: [InputViewModelProtocol] = []
    var latestFee: BalanceViewModelProtocol? { fees.last ?? nil }
    func didReceiveAssetBalanceViewModel(_ assetBalanceViewModel: AssetBalanceViewModelProtocol) {
        assets.append(assetBalanceViewModel)
    }

    func didReceiveAmountInputViewModel(_ amountInputViewModel: IAmountInputViewModel) {
        amounts.append(amountInputViewModel)
    }

    func didReceiveFeeViewModel(_ feeViewModel: BalanceViewModelProtocol?) { fees.append(feeViewModel) }
    func didReceiveViewModel(_ viewModel: StakingPoolCreateViewModel) { models.append(viewModel) }
    func didReceive(nameViewModel: InputViewModelProtocol) { names.append(nameViewModel) }
}

@MainActor
final class PoolCreateControllerFixture {
    let output = PoolCreateControllerOutput()
    let locale: LocalizationManager
    let controller: StakingPoolCreateViewController
    let models: BalanceViewModelFactory
    var layout: StakingPoolCreateViewLayout { controller.rootView }

    init() throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        let asset = SendPresenterFixture.chainAsset(chainId: "pool-create-ui", symbol: "DOT", precision: 2)
        models = BalanceViewModelFactory(
            targetAssetInfo: asset.assetDisplayInfo,
            selectedMetaAccount: PoolCreateContractFixture.wallet("ui", byte: 4)
        )
        controller = StakingPoolCreateViewController(output: output, localizationManager: locale)
        controller.loadViewIfNeeded()
    }

    func amount(_ value: Decimal?) -> IAmountInputViewModel {
        models.createBalanceInputViewModel(value).value(for: Locale(identifier: "en"))
    }

    @discardableResult
    func bindName(_ text: String) -> InputViewModelProtocol {
        let model = InputViewModel(inputHandler: InputHandler(value: text, predicate: NSPredicate.notEmpty))
        controller.didReceive(nameViewModel: model)
        return model
    }
}

final class PoolCreateControllerOutput: StakingPoolCreateViewOutput {
    var loads = 0
    var actions: [String] = []
    var percentages: [Float] = []
    var amounts: [Decimal] = []
    var namesChanged = 0
    func didLoad(view _: StakingPoolCreateViewInput) { loads += 1 }
    func selectAmountPercentage(_ percentage: Float) { percentages.append(percentage) }
    func updateAmount(_ newValue: Decimal) { amounts.append(newValue) }
    func nominatorDidTapped() { actions.append("nominator") }
    func bouncerDidTapped() { actions.append("bouncer") }
    func createDidTapped() { actions.append("create") }
    func backDidTapped() { actions.append("back") }
    func nameTextFieldInputValueChanged() { namesChanged += 1 }
    func rootDidTapped() { actions.append("root") }
}
