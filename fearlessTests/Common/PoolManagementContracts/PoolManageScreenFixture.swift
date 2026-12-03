import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
struct PoolManageScreenFixture {
    let asset: ChainAsset
    let wallet: MetaAccountModel
    let interactor: PoolManageInput
    let router: PoolManageRouter
    let logger: PoolManageLogger
    let locale: LocalizationManager
    let presenter: StakingPoolManagementPresenter
    let view: StakingPoolManagementViewController

    var root: StakingPoolManagementViewLayout { view.rootView }
    static let account = Data(repeating: 7, count: 32)
    static let pallet = Data("py/nopls".utf8)

    init(status: NominationViewStatus? = nil) throws {
        let asset = PoolManageModels.asset()
        let wallet = PoolManageModels.wallet()
        let interactor = PoolManageInput()
        let router = PoolManageRouter()
        let logger = PoolManageLogger()
        let locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        let presenter = StakingPoolManagementPresenter(
            interactor: interactor,
            router: router,
            localizationManager: locale,
            chainAsset: asset,
            wallet: wallet,
            viewModelFactory: StakingPoolManagementViewModelFactory(chainAsset: asset),
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: asset.assetDisplayInfo,
                selectedMetaAccount: wallet
            ),
            rewardCalculator: StakinkPoolRewardCalculator(),
            status: status,
            logger: logger
        )
        let view = StakingPoolManagementViewController(output: presenter, localizationManager: locale)
        self.asset = asset
        self.wallet = wallet
        self.interactor = interactor
        self.router = router
        self.logger = logger
        self.locale = locale
        self.presenter = presenter
        self.view = view
        view.loadViewIfNeeded()
        XCTAssertEqual(wallet.fetch(for: asset.chain.accountRequest())?.accountId, Self.account)
        XCTAssertTrue(asset.isUtility)
    }

    func member(points: String = "1234", chunks: [(UInt32, String)] = [(6, "100"), (7, "200"), (8, "400")])
        throws -> StakingPoolMember {
        let object: [String: Any] = ["poolId": "17", "points": points, "lastRecordedRewardCounter": "0",
                                     "unbondingEras": chunks.map { ["era": String($0.0), "value": $0.1] }]
        return try JSONDecoder()
            .decode(StakingPoolMember.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func pool(
        id: String = "17",
        name: String = "Fixture pool",
        nominator: Data? = Data(repeating: 7, count: 32)
    ) throws -> StakingPool {
        var roles = ["depositor": Self.account.base64EncodedString(), "root": Self.account.base64EncodedString()]
        roles["nominator"] = nominator?.base64EncodedString()
        let object: [String: Any] = ["points": "5000", "state": ["Open"], "memberCounter": "2", "roles": roles]
        let info = try JSONDecoder()
            .decode(StakingPoolInfo.self, from: JSONSerialization.data(withJSONObject: object))
        return StakingPool(id: id, info: info, name: name)
    }

    func nomination(targets: [Data] = []) throws -> Nomination {
        let object: [String: Any] = ["targets": targets.map { $0.base64EncodedString() }, "submittedIn": "5"]
        return try JSONDecoder().decode(Nomination.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func era(_ era: UInt32 = 7) {
        presenter.didReceive(eraStakersInfo: EraStakersInfo(activeEra: era, validators: []))
    }

    func participating() throws {
        presenter.didReceive(stakingPool: try pool())
        presenter.didReceive(stakeInfo: try member())
        era()
    }
}

final class PoolManageInput: StakingPoolManagementInteractorInput {
    weak var output: StakingPoolManagementInteractorOutput?
    var setups = 0
    var balanceAccounts: [Data] = []
    var nominationAccounts: [Data] = []
    func setup(with output: StakingPoolManagementInteractorOutput) { self.output = output
        setups += 1
    }

    func fetchPoolBalance(poolAccountId: AccountId) { balanceAccounts.append(poolAccountId) }
    func fetchPoolNomination(poolStashAccountId: AccountId) { nominationAccounts.append(poolStashAccountId) }
}

final class PoolManageLogger: LoggerProtocol {
    var errors: [String] = []
    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func warning(message _: String, file _: String, function _: String, line _: Int) {}
    func error(message: String, file _: String, function _: String, line _: Int) { errors.append(message) }
    func customError(error: Error, file _: String, function _: String, line _: Int) {
        errors.append(error.localizedDescription)
    }
}
