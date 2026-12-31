import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class PoolPresenterFixture {
    let model = PoolMainModelFixture()
    let interactor = PoolPresenterInteractor()
    let router = PoolPresenterRouter()
    let view = PoolPresenterView()
    let module = StakingMainPresenterModule()
    let presenter: StakingPoolMainPresenter

    init(load: Bool = true) throws {
        presenter = StakingPoolMainPresenter(
            interactor: interactor, router: router,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en")),
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: model.asset.assetDisplayInfo, selectedMetaAccount: model.wallet
            ), moduleOutput: module, viewModelFactory: model.factory,
            chainAsset: model.asset, wallet: model.wallet, logger: nil
        )
        if load { presenter.didLoad(view: view) }
    }

    func balance(_ amount: BigUInt = 10000) { presenter.didReceive(accountInfo: AccountInfo(ethBalance: amount)) }
    func pool(_ status: String = "Open") throws { presenter.didReceive(stakingPool: try model.pool(status)) }
    func flush() {
        let done = XCTestExpectation(description: "pool presenter main delivery")
        DispatchQueue.main.async { done.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 2), .completed)
    }

    func nominator(nominated: Bool = false) throws {
        try pool()
        presenter.didReceive(stakeInfo: try model.member())
        presenter.didReceive(pendingRewards: 56)
        presenter.didReceive(era: 7)
        presenter.didReceive(nomination: nominated ? try model.nomination() : nil)
        flush()
    }
}

final class PoolPresenterInteractor: StakingPoolMainInteractorInput {
    weak var output: StakingPoolMainInteractorOutput?
    var setups = 0
    var onSetup: ((StakingPoolMainInteractorOutput) -> Void)?
    var saved: [ChainAsset] = []
    var updates: [ChainAsset] = []
    var expansions: [Bool] = []
    var balanceAccounts: [Data] = []
    var nominationAccounts: [Data] = []
    func setup(with output: StakingPoolMainInteractorOutput) { self.output = output; setups += 1; onSetup?(output) }
    func updateWithChainAsset(_ chainAsset: ChainAsset) { updates.append(chainAsset) }
    func save(chainAsset: ChainAsset) { saved.append(chainAsset) }
    func saveNetworkInfoViewExpansion(isExpanded: Bool) { expansions.append(isExpanded) }
    func fetchPoolBalance(poolRewardAccountId: AccountId) { balanceAccounts.append(poolRewardAccountId) }
    func fetchPoolNomination(poolStashAccountId: AccountId) { nominationAccounts.append(poolStashAccountId) }
}

final class PoolPresenterView: UIViewController, StakingPoolMainViewInput {
    var balances: [BalanceViewModelProtocol] = []
    var assets: [ChainAsset] = []
    var estimates: [StakingEstimationViewModel] = []
    var networks: [[LocalizableResource<NetworkInfoContentViewModel>]] = []
    var nominations: [LocalizableResource<NominationViewModelProtocol>?] = []
    func didReceiveBalanceViewModel(_ balanceViewModel: BalanceViewModelProtocol) { balances.append(balanceViewModel) }
    func didReceiveChainAsset(_ chainAsset: ChainAsset) { assets.append(chainAsset) }
    func didReceiveEstimationViewModel(_ viewModel: StakingEstimationViewModel) { estimates.append(viewModel) }
    func didReceiveNetworkInfoViewModels(_ viewModels: [LocalizableResource<NetworkInfoContentViewModel>]) {
        networks.append(viewModels)
    }

    func didReceiveNominatorStateViewModel(_ viewModel: LocalizableResource<NominationViewModelProtocol>?) {
        nominations.append(viewModel)
    }
}
