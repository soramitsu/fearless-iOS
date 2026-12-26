import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class LocksPresentationFixture {
    let view = LocksPresentationView()
    let interactor = LocksPresentationInteractor()
    let router = LocksPresentationRouter()
    let presenter: BalanceLocksDetailPresenter

    init(paraId: String? = nil) throws {
        let wallet = AccountGenerator.generateMetaAccount()
        let base = SendPresenterFixture.chainAsset(chainId: "locks", symbol: "TOK", precision: 6)
        let chain = ChainModel(rank: nil, disabled: false, chainId: "locks", parentId: paraId == nil ? nil : "relay", paraId: paraId, name: "Locks", assets: [base.asset], xcm: nil, nodes: [], addressPrefix: 42, icon: nil, iosMinAppVersion: nil, identityChain: nil)
        let asset = ChainAsset(chain: chain, asset: base.asset)
        presenter = try BalanceLocksDetailPresenter(
            interactor: interactor, router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")), logger: nil,
            viewModelFactory: BalanceLockDetailViewModelFactoryDefault(balanceViewModelFactory: BalanceViewModelFactory(targetAssetInfo: asset.asset.displayInfo, selectedMetaAccount: wallet), chainAsset: asset),
            chainAsset: asset, selectedCurrency: wallet.selectedCurrency
        )
        XCTAssertEqual(chain.isRelaychain, paraId == nil)
    }

    func ready() async {
        await withCheckedContinuation { continuation in
            view.loadingFinished = { continuation.resume() }
            presenter.didLoad(view: view)
        }
    }

    func resolve(_ category: Int) async {
        switch category {
        case 0: await presenter.didReceiveStakingLocks(StakingLocks(staked: 1, unstaking: 2, redeemable: 3, claimable: nil))
        case 1: await presenter.didReceiveNominationPoolLocks(StakingLocks(staked: 4, unstaking: 5, redeemable: 6, claimable: 7))
        case 2: await presenter.didReceiveGovernanceLocks(8)
        case 3: await presenter.didReceiveCrowdloanLocks(9)
        case 4: await presenter.didReceiveVestingLocks(10)
        default: XCTFail("Unknown test category")
        }
    }

    func resolveAll() async {
        for category in 0 ..< 5 {
            await resolve(category)
        }
    }

    func amount(_ resource: LocalizableResource<BalanceViewModelProtocol>?) -> String? {
        resource?.value(for: Locale(identifier: "en")).amount
    }

    func amount(_ category: String) -> String? {
        amount(view.values[category]?.last ?? nil)
    }
}

@MainActor
final class LocksPresentationView: BalanceLocksDetailViewInput {
    let controller = UIViewController()
    var isSetup: Bool {
        true
    }

    var staking: [BalanceLocksDetailStakingViewModel?] = []
    var pools: [BalanceLocksDetailPoolViewModel?] = []
    var values: [String: [LocalizableResource<BalanceViewModelProtocol>?]] = [:]
    var hints: [String?] = []
    var loadingFinished: (() -> Void)?

    func didReceiveStakingLocksViewModel(_ viewModel: BalanceLocksDetailStakingViewModel?) async {
        staking.append(viewModel)
    }

    func didReceivePoolLocksViewModel(_ viewModel: BalanceLocksDetailPoolViewModel?) async {
        pools.append(viewModel)
    }

    func didReceiveLiquidityPoolLocksViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        values["liquidity", default: []].append(viewModel)
    }

    func didReceiveGovernanceLocksViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        values["governance", default: []].append(viewModel)
    }

    func didReceiveCrowdloanLocksViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        values["crowdloan", default: []].append(viewModel)
    }

    func didReceiveVestingHint(_ hint: String?) async {
        hints.append(hint)
    }

    func didReceiveTotalLocksViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        values["total", default: []].append(viewModel)
    }

    func didReceiveAssetFrozenViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        values["frozen", default: []].append(viewModel)
    }

    func didReceiveAssetBlockedViewModel(_ viewModel: LocalizableResource<BalanceViewModelProtocol>?) async {
        values["blocked", default: []].append(viewModel)
        let completion = loadingFinished; loadingFinished = nil; completion?()
    }
}

final class LocksPresentationInteractor: BalanceLocksDetailInteractorInput {
    weak var output: BalanceLocksDetailInteractorOutput?
    var setups = 0
    func setup(with output: BalanceLocksDetailInteractorOutput) {
        self.output = output; setups += 1
    }
}

final class LocksPresentationRouter: BalanceLocksDetailRouterInput {
    var dismissed: [ControllerBackedProtocol?] = []
    func dismiss(view: ControllerBackedProtocol?) {
        dismissed.append(view)
    }
}
