import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class StakingAmountParachainOwnershipTests: XCTestCase {
    func testStateDoesNotKeepAReplacedScreenObserverAlive() {
        let f = StakingAmountParachainFixture()
        var observer: StakingAmountStateOutput? = StakingAmountStateOutput()
        weak var weakObserver = observer
        f.state.setStateListener(observer)
        defer { f.state.setStateListener(nil) }
        observer = nil
        XCTAssertNil(weakObserver, "The model must not own a screen observer after its owner releases it")
    }

    func testSetupDoesNotCreateAPresenterStateRetainCycle() {
        let f = StakingAmountParachainFixture()
        var presenter: StakingAmountPresenter? = makePresenter(f)
        weak var weakPresenter = presenter
        presenter?.setup()
        defer { f.state.setStateListener(nil) }
        presenter = nil
        XCTAssertNil(weakPresenter, "Closing the owner must release the presenter even while the model is retained")
    }

    private func makePresenter(_ f: StakingAmountParachainFixture) -> StakingAmountPresenter {
        let balance = BalanceViewModelFactory(targetAssetInfo: f.asset.assetDisplayInfo, selectedMetaAccount: f.wallet)
        let validators = StakingDataValidatingFactory(presentable: f.messages, balanceFactory: balance)
        validators.view = f.validationView
        let presenter = StakingAmountPresenter(
            asset: f.asset.asset, chain: f.asset.chain, selectedAccount: f.wallet,
            rewardDestViewModelFactory: RewardDestinationViewModelFactory(
                balanceViewModelFactory: balance, iconGenerator: UniversalIconGenerator(), chainAsset: f.asset
            ), balanceViewModelFactory: balance, dataValidatingFactory: validators,
            applicationConfig: ApplicationConfig.shared, logger: PoolManageLogger(),
            viewModelState: f.state, viewModelFactory: f.factory
        )
        presenter.interactor = StakingAmountPresenterInput()
        presenter.wireframe = StakingAmountPresenterRouter()
        return presenter
    }
}
