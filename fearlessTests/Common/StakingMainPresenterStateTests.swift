import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class StakingMainPresenterStateTests: XCTestCase {
    func testSetupOnlyStartsInteractorOnce() {
        let fixture = StakingPresenterFixture()
        fixture.presenter.setup()
        fixture.presenter.setup()
        XCTAssertEqual(fixture.interactor.setups, 1)
    }

    func testSynchronousSetupReentryCannotStartDuplicateSubscriptions() {
        let fixture = StakingPresenterFixture()
        fixture.interactor.onSetup = { [weak fixture] in
            fixture?.interactor.onSetup = nil
            fixture?.presenter.setup()
        }
        fixture.presenter.setup()
        XCTAssertEqual(fixture.interactor.setups, 1)
    }

    func testAppearanceAndDisappearanceForwardSubscriptionActivity() {
        let fixture = StakingPresenterFixture()
        fixture.presenter.didTriggerViewWillAppear()
        fixture.presenter.didTriggerViewWillDisappear()
        XCTAssertEqual(fixture.interactor.activity, [true, false])
    }

    func testHeaderWaitsForBothAddressAndAsset() {
        let fixture = StakingPresenterFixture()
        fixture.presenter.didReceive(selectedAddress: "Alice")
        XCTAssertTrue(fixture.view.headers.isEmpty)
        fixture.presenter.didReceive(newChainAsset: fixture.asset)
        XCTAssertTrue(fixture.view.headers.isEmpty)
        fixture.presenter.didReceive(selectedAddress: "Alice")
        XCTAssertEqual(fixture.view.headers.last?.address, "Alice")
        XCTAssertEqual(fixture.view.headers.last?.assetName, fixture.asset.chain.name)
    }

    func testBalanceUsesAssetPrecision() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance(1234)
        XCTAssertEqual(fixture.modelFactory.balances.last, Decimal(string: "12.34"))
    }

    func testMissingAccountClearsPreviousBalance() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        fixture.presenter.didReceive(accountInfo: nil)
        XCTAssertEqual(fixture.modelFactory.balances.last, 0)
    }

    func testAddressReplacementCannotDisplayPriorWalletBalance() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        fixture.presenter.didReceive(selectedAddress: "Bob")
        XCTAssertEqual(fixture.view.headers.last?.address, "Bob")
        XCTAssertEqual(fixture.modelFactory.balances.last, 0)
    }

    func testDuplicateAddressNotificationPreservesCurrentBalance() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        fixture.presenter.didReceive(selectedAddress: "Alice")
        XCTAssertEqual(fixture.modelFactory.balances.last, 10)
    }

    func testAssetReplacementCannotDisplayPreviousAssetBalance() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        let next = SendPresenterFixture.chainAsset(chainId: "staking-b", symbol: "STB", precision: 8)
        fixture.presenter.didReceive(newChainAsset: next)
        fixture.presenter.didReceive(selectedAddress: "Alice")
        XCTAssertEqual(fixture.view.headers.last?.assetName, next.chain.name)
        XCTAssertEqual(fixture.modelFactory.balances.last, 0)
    }

    func testDuplicateAssetNotificationPreservesBalanceAndNetwork() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        fixture.presenter.didReceive(networkStakingInfo: fixture.network())
        fixture.presenter.didReceive(newChainAsset: fixture.asset)
        XCTAssertEqual(fixture.modelFactory.balances.last, 10)
        XCTAssertNotNil(fixture.view.networkModels.last.flatMap { $0 })
    }

    func testWalletReplacementPublishesNewWalletContextWithoutOldBalance() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        let next = AccountGenerator.generateMetaAccount()
        fixture.presenter.didReceive(selectedWallet: next)
        XCTAssertEqual(fixture.modelFactory.wallets.last?.metaId, next.metaId)
        XCTAssertEqual(fixture.modelFactory.balances.last, 0)
    }

    func testNoStashAmountCanBeUpdatedAndPercentageUsesAvailableBalance() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.didReceive(stashItem: nil)
        fixture.loadBalance(1200)
        fixture.presenter.updateAmount(3)
        XCTAssertEqual(fixture.presenter.amount, 3)
        fixture.presenter.selectAmountPercentage(0.25)
        XCTAssertEqual(fixture.presenter.amount, 3)
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.presenter.amount, 12)
    }

    func testPercentageAfterAddressChangeCannotUseOldBalance() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        fixture.presenter.didReceive(selectedAddress: "Bob")
        fixture.presenter.didReceive(stashItem: nil)
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.presenter.amount ?? 0, 0)
    }

    func testNetworkInformationClearsWhenAssetChanges() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.didReceive(networkStakingInfo: fixture.network())
        XCTAssertNotNil(fixture.view.networkModels.last.flatMap { $0 })
        fixture.presenter.didReceive(newChainAsset: SendPresenterFixture.chainAsset(
            chainId: "other", symbol: "OTR", precision: 2
        ))
        XCTAssertNil(fixture.view.networkModels.last.flatMap { $0 })
    }

    func testMinimumNominatorBondRefreshesNetworkModel() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.didReceive(networkStakingInfo: fixture.network())
        fixture.presenter.didReceiveMinNominatorBond(result: .success(500))
        XCTAssertEqual(fixture.modelFactory.minimums.last.flatMap { $0 }, 500)
        fixture.presenter.didReceiveMinNominatorBond(result: .success(nil))
        XCTAssertNil(fixture.modelFactory.minimums.last.flatMap { $0 })
    }

    func testExpansionInputPersistsAndStoredValueReachesView() {
        let fixture = StakingPresenterFixture()
        fixture.presenter.networkInfoViewDidChangeExpansion(isExpanded: true)
        fixture.presenter.networkInfoViewDidChangeExpansion(isExpanded: false)
        fixture.presenter.networkInfoViewExpansion(isExpanded: true)
        XCTAssertEqual(fixture.interactor.expansions, [true, false])
        XCTAssertEqual(fixture.view.expansions, [true])
    }

    func testAssetAndWalletPickersReceiveCurrentContext() {
        let fixture = StakingPresenterFixture()
        fixture.presenter.performAssetSelection()
        XCTAssertNil(fixture.router.assetSelections.last.flatMap { $0 })
        fixture.select()
        fixture.presenter.performAssetSelection()
        fixture.presenter.performAccountAction()
        XCTAssertEqual(fixture.router.assetSelections.last.flatMap { $0 }, fixture.asset)
        XCTAssertEqual(fixture.router.accountSelections, 1)
    }

    func testStoryNavigationRequiresAssetAndKeepsRequestedIndex() {
        let fixture = StakingPresenterFixture()
        fixture.presenter.selectStory(at: 2)
        XCTAssertTrue(fixture.router.storySelections.isEmpty)
        fixture.select()
        fixture.presenter.selectStory(at: 2)
        XCTAssertEqual(fixture.router.storySelections.first?.0, 2)
        XCTAssertEqual(fixture.router.storySelections.first?.1, fixture.asset)
    }

    func testRewardDetailsUseCompoundAnnualMaximumAndAverage() throws {
        let fixture = StakingPresenterFixture()
        fixture.presenter.performRewardInfoAction()
        XCTAssertTrue(fixture.router.rewardDetails.isEmpty)
        let engine = RewardEngineFixture.relay()
        fixture.presenter.didReceive(calculator: engine)
        fixture.presenter.performRewardInfoAction()
        let details = try XCTUnwrap(fixture.router.rewardDetails.last)
        XCTAssertEqual(details.0, engine.calculatorReturn(isCompound: true, period: .year, type: .max()))
        XCTAssertEqual(details.1, engine.calculatorReturn(isCompound: true, period: .year, type: .avg))
    }
}
