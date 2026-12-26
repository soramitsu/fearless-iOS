import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class StakingPresenterFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let view = StakingMainPresenterView()
    let router = StakingMainPresenterRouter()
    let interactor = StakingMainPresenterInteractor()
    let module = StakingMainPresenterModule()
    let modelFactory = StakingMainPresenterModelFactory()
    let validator = StakingValidatorFixture()
    let presenter: StakingMainPresenter
    let asset = SendPresenterFixture.chainAsset(chainId: "staking-a", symbol: "STA", precision: 2)
    private let previousWallet: MetaAccountModel?

    init(dataValidatingFactory: StakingDataValidatingFactoryProtocol? = nil) {
        previousWallet = SelectedWalletSettings.shared.value
        // Tests change only the simulator process's in-memory selection, never persisted storage.
        SelectedWalletSettings.shared.internalValue = wallet
        let stateFactory = StakingStateViewModelFactory(
            analyticsRewardsViewModelFactoryBuilder: { asset, balanceFactory in
                AnalyticsRewardsViewModelFactory(
                    assetInfo: asset.assetDisplayInfo,
                    balanceViewModelFactory: balanceFactory,
                    calendar: Calendar(identifier: .gregorian)
                )
            }, selectedMetaAccount: wallet, eventCenter: EventCenter()
        )
        presenter = StakingMainPresenter(
            stateViewModelFactory: stateFactory,
            networkInfoViewModelFactory: modelFactory,
            viewModelFacade: StakingViewModelFacade(selectedMetaAccount: wallet),
            dataValidatingFactory: dataValidatingFactory ?? validator.factory, logger: nil,
            selectedMetaAccount: wallet, moduleOutput: module
        )
        presenter.view = view
        presenter.wireframe = router
        presenter.interactor = interactor
    }

    deinit { SelectedWalletSettings.shared.internalValue = previousWallet }

    func select() {
        presenter.didReceive(newChainAsset: asset)
        presenter.didReceive(selectedAddress: "Alice")
    }

    func loadBalance(_ amount: BigUInt = 1000) {
        presenter.didReceive(accountInfo: AccountInfo(ethBalance: amount))
    }

    func bond(role: String = "bonded") throws {
        let address = try XCTUnwrap(validator.account().toAddress())
        presenter.didReceive(stashItem: StashItem(stash: address, controller: address))
        let ledger = try JSONDecoder().decode(StakingLedger.self, from: Data("""
        {"stash":"AQID","total":"1000","active":"500","unlocking":[],"claimedRewards":[]}
        """.utf8))
        presenter.didReceive(ledgerInfo: ledger)
        try presenter.didReceive(nomination: role == "nominator" ? nomination() : nil)
        presenter.didReceive(validatorPrefs: role == "validator" ? ValidatorPrefs(commission: 0, blocked: false) : nil)
    }

    func nomination() throws -> Nomination {
        try JSONDecoder().decode(Nomination.self, from: Data("""
        {"targets":["AQID","AQID","BAUG"],"submittedIn":"10"}
        """.utf8))
    }

    func network() -> NetworkStakingInfo {
        .relaychain(
            baseInfo: BaseStakingInfo(lockUpPeriod: 28, minimalBalance: 100, minStakeAmongActiveNominators: 200),
            relaychainInfo: RelaychainStakingInfo(
                stakingDuration: StakingDuration(session: 14400, era: 86400, unlocking: 2_419_200),
                totalStake: 10000, activeNominatorsCount: 30
            )
        )
    }
}

final class StakingMainPresenterView: UIViewController, StakingMainViewProtocol {
    var headers: [StakingMainViewModel] = []
    var networkModels: [LocalizableResource<NetworkStakingInfoViewModelProtocol>?] = []
    var states: [StakingViewState] = []
    var expansions: [Bool] = []
    var estimates: [StakingEstimationViewModel] = []
    var stories: [LocalizableResource<StoriesModel>] = []
    func didReceive(viewModel: StakingMainViewModel?) {
        if let viewModel { headers.append(viewModel) }
    }
    func didRecieveNetworkStakingInfo(viewModel: LocalizableResource<NetworkStakingInfoViewModelProtocol>?) {
        networkModels.append(viewModel)
    }

    func didReceiveStakingState(viewModel: StakingViewState) { states.append(viewModel) }
    func expandNetworkInfoView(_ isExpanded: Bool) { expansions.append(isExpanded) }
    func didReceive(stakingEstimationViewModel: StakingEstimationViewModel) {
        estimates.append(stakingEstimationViewModel)
    }

    func didReceive(stories: LocalizableResource<StoriesModel>) { self.stories.append(stories) }
    func applyLocalization() {}
}

final class StakingMainPresenterInteractor: StakingMainInteractorInputProtocol {
    var setups = 0
    var onSetup: (() -> Void)?
    var activity: [Bool] = []
    var expansions: [Bool] = []
    var saved: [ChainAsset] = []
    func setup() { setups += 1; onSetup?() }
    func saveNetworkInfoViewExpansion(isExpanded: Bool) { expansions.append(isExpanded) }
    func save(chainAsset: ChainAsset) { saved.append(chainAsset) }
    func changeActiveState(_ isActive: Bool) { activity.append(isActive) }
}

final class StakingMainPresenterModule: StakingMainModuleOutput {
    var switches: [AssetSelectionStakingType] = []
    func didSwitchStakingType(_ type: AssetSelectionStakingType) { switches.append(type) }
}

final class StakingMainPresenterModelFactory: NetworkInfoViewModelFactoryProtocol {
    let real = NetworkInfoViewModelFactory()
    var balances: [Decimal] = []
    var wallets: [MetaAccountModel] = []
    var minimums: [BigUInt?] = []
    func createMainViewModel(
        from address: AccountAddress, chainAsset: ChainAsset, balance: Decimal,
        selectedMetaAccount: MetaAccountModel
    ) -> StakingMainViewModel {
        balances.append(balance)
        wallets.append(selectedMetaAccount)
        return real.createMainViewModel(
            from: address, chainAsset: chainAsset, balance: balance, selectedMetaAccount: selectedMetaAccount
        )
    }

    func createNetworkStakingInfoViewModel(
        with networkStakingInfo: NetworkStakingInfo, chainAsset: ChainAsset,
        minNominatorBond: BigUInt?, priceData: PriceData?, selectedMetaAccount: MetaAccountModel
    ) -> LocalizableResource<NetworkStakingInfoViewModelProtocol> {
        minimums.append(minNominatorBond)
        return real.createNetworkStakingInfoViewModel(
            with: networkStakingInfo, chainAsset: chainAsset, minNominatorBond: minNominatorBond,
            priceData: priceData, selectedMetaAccount: selectedMetaAccount
        )
    }
}
