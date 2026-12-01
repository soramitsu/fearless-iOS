import SoraFoundation
import SoraUI
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class PoolInfoFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "pool-info", symbol: "POOL", precision: 2)
    let wallet: fearless.MetaAccountModel
    let interactor = PoolInfoInteractor()
    let router = PoolInfoRouter()
    let view = PoolInfoView()
    let factory: StakingPoolInfoViewModelFactory
    let presenter: StakingPoolInfoPresenter

    init(load: Bool = true, status: NominationViewStatus? = nil, account: Data? = Data(repeating: 1, count: 32)) throws {
        wallet = Self.wallet(account)
        factory = StakingPoolInfoViewModelFactory(
            chainAsset: asset,
            balanceViewModelFactory: BalanceViewModelFactory(targetAssetInfo: asset.assetDisplayInfo, selectedMetaAccount: wallet)
        )
        presenter = try StakingPoolInfoPresenter(
            interactor: interactor, router: router, viewModelFactory: factory,
            chainAsset: asset, logger: nil, wallet: wallet, status: status,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        if load {
            presenter.didLoad(view: view)
        }
    }

    static func wallet(_ account: Data?) -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(
            metaId: "pool-info-" + (account?.base64EncodedString() ?? "missing"), name: "Pool wallet",
            substrateAccountId: account, substrateCryptoType: 0, substratePublicKey: account,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: true, favouriteChainIds: []
        )
    }

    func pool(
        id: String = "17", state: String = "Open", name: String = "Example pool",
        root: Data? = Data(repeating: 1, count: 32), members: String = "2", points: String = "12345"
    ) throws -> StakingPool {
        var roles = ["depositor": Data(repeating: 8, count: 32).base64EncodedString(),
                     "nominator": Data(repeating: 2, count: 32).base64EncodedString(),
                     "bouncer": Data(repeating: 3, count: 32).base64EncodedString()]
        roles["root"] = root?.base64EncodedString()
        let object: [String: Any] = ["points": points, "state": [state], "memberCounter": members, "roles": roles]
        let info = try JSONDecoder().decode(StakingPoolInfo.self, from: JSONSerialization.data(withJSONObject: object))
        return StakingPool(id: id, info: info, name: name)
    }

    func ready() throws {
        try presenter.didReceive(stakingPool: pool())
        presenter.didReceiveValidators(validators: .empty())
    }

    func dependencies(poolId: String = "17", pallet: Data = Data("py/nopls".utf8), era: EraIndex = 7) throws {
        try presenter.didReceive(stakingPool: pool(id: poolId))
        presenter.didReceive(palletIdResult: .success(pallet))
        presenter.didReceive(activeEra: .success(ActiveEraInfo(index: era)))
    }

    func model(
        pool: StakingPool? = nil,
        roles: StakingPoolRoles? = nil,
        validators: YourValidatorsModel = .empty()
    ) throws -> StakingPoolInfoViewModel {
        let actual = try pool ?? self.pool()
        return factory.buildViewModel(
            validators: validators,
            stakingPool: actual,
            locale: Locale(identifier: "en"),
            roles: roles ?? actual.info.roles,
            wallet: wallet
        )
    }

    static func status(_ value: NominationViewStatus?) -> String {
        guard let value = value else { return "nil" }
        switch value {
        case .undefined: return "undefined"
        case let .active(era): return "active:\(era)"
        case let .inactive(era): return "inactive:\(era)"
        case .waiting: return "waiting"
        case .validatorsNotSelected: return "validatorsNotSelected"
        }
    }
}

final class PoolInfoInteractor: StakingPoolInfoInteractorInput {
    weak var output: StakingPoolInfoInteractorOutput?
    var setups = 0
    var requests: [(Data, EraIndex)] = []
    func setup(with output: StakingPoolInfoInteractorOutput) {
        self.output = output; setups += 1
    }

    func fetchPoolNomination(poolStashAccountId: AccountId, activeEra: EraIndex) {
        requests.append((poolStashAccountId, activeEra))
    }
}

final class PoolInfoView: UIViewController, StakingPoolInfoViewInput {
    var models: [StakingPoolInfoViewModel] = []
    var statuses: [NominationViewStatus?] = []
    var starts = 0
    var stops = 0
    func didReceive(viewModel: StakingPoolInfoViewModel) {
        models.append(viewModel)
    }

    func didReceive(status: NominationViewStatus?) {
        statuses.append(status)
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
    }
}

final class PoolInfoRouter: StakingPoolInfoRouterInput {
    var dismissals = 0
    var validators: [(ChainAsset, fearless.MetaAccountModel)] = []
    var selectors: [(Int, WalletsManagmentModuleOutput?)] = []
    var updates: [(StakingPoolRoles, String, ChainAsset, fearless.MetaAccountModel)] = []
    var copied = 0
    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }

    func presentStatus(with _: ApplicationStatusAlertEvent, animated _: Bool) {
        copied += 1
    }

    func proceedToSelectValidatorsStart(from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: fearless.MetaAccountModel) {
        validators.append((chainAsset, wallet))
    }

    func showWalletManagment(contextTag: Int, from _: ControllerBackedProtocol?, moduleOutput: WalletsManagmentModuleOutput?) {
        selectors.append((contextTag, moduleOutput))
    }

    func showUpdateRoles(
        roles: StakingPoolRoles,
        poolId: String,
        chainAsset: ChainAsset,
        wallet: fearless.MetaAccountModel,
        from _: ControllerBackedProtocol?
    ) {
        updates.append((roles, poolId, chainAsset, wallet))
    }
}

final class PoolInfoScreenOutput: StakingPoolInfoViewOutput {
    var events: [String] = []
    func didLoad(view _: StakingPoolInfoViewInput) {
        events.append("load")
    }

    func willAppear(view _: StakingPoolInfoViewInput) {
        events.append("appear")
    }

    func didTapCloseButton() {
        events.append("close")
    }

    func didTapValidators() {
        events.append("validators")
    }

    func nominatorDidTapped() {
        events.append("nominator")
    }

    func bouncerDidTapped() {
        events.append("bouncer")
    }

    func rootDidTapped() {
        events.append("root")
    }

    func saveRolesDidTapped() {
        events.append("save")
    }

    func copyAddressTapped() {
        events.append("copy")
    }
}
