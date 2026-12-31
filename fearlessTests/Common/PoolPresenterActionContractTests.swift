import BigInt
import SSFModels
import XCTest
@testable import fearless

final class PoolPresenterActionContractTests: XCTestCase {
    func testLoadingBindsInteractorOutputAndInitialEmptyState() throws {
        let fixture = try PoolPresenterFixture(); fixture.flush()
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertTrue(fixture.interactor.output === fixture.presenter)
        XCTAssertNil(fixture.view.nominations.last ?? nil)
    }

    func testSelectingAssetUsesPoolModeAndCurrentAsset() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.didTapSelectAsset()
        XCTAssertEqual(fixture.router.selectors, [.pool(chainAsset: fixture.model.asset)])
    }

    func testAccountSelectorIsOpenedOncePerAction() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.didTapAccountSelection()
        XCTAssertEqual(fixture.router.accountSelections, 1)
    }

    func testNetworkExpansionPersistsBothStates() throws {
        let fixture = try PoolPresenterFixture()
        fixture.presenter.networkInfoViewDidChangeExpansion(isExpanded: true)
        fixture.presenter.networkInfoViewDidChangeExpansion(isExpanded: false)
        XCTAssertEqual(fixture.interactor.expansions, [true, false])
    }

    func testNoAmountStartsSetupWithNoArtificialBalance() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.didTapStartStaking()
        XCTAssertNil(fixture.router.setups.last?.amount)
        XCTAssertEqual(fixture.router.setups.last?.wallet.metaId, fixture.model.wallet.metaId)
        XCTAssertEqual(fixture.router.setups.last?.asset.chainAssetId, fixture.model.asset.chainAssetId)
    }

    func testAbsoluteInputIsPassedWithoutTokenPrecisionConversion() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance()
        fixture.presenter.updateAmount(try XCTUnwrap(Decimal(string: "12.34"))); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, Decimal(string: "12.34"))
    }

    func testPercentageInputUsesSpendableBalance() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance()
        fixture.presenter.selectAmountPercentage(0.25); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 25)
    }

    func testPercentageInputRecomputesAfterBalanceUpdate() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance()
        fixture.presenter.selectAmountPercentage(0.5); fixture.balance(5000); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 25)
    }

    func testAbsoluteInputDoesNotChangeWhenBalanceChanges() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance()
        fixture.presenter.updateAmount(12); fixture.balance(5000); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 12)
    }

    func testMissingBalanceResetsPercentageAmount() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance()
        fixture.presenter.selectAmountPercentage(0.5)
        fixture.presenter.didReceive(accountInfo: nil); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 0)
    }

    func testCurrentWalletIdentityIsUsedForNewSetup() throws {
        let fixture = try PoolPresenterFixture(); let wallet = AccountGenerator.generateMetaAccount()
        fixture.presenter.didReceive(wallet: wallet); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.wallet.metaId, wallet.metaId)
    }

    func testCurrentAssetIdentityIsUsedForNewSetup() throws {
        let fixture = try PoolPresenterFixture()
        let asset = SendPresenterFixture.chainAsset(chainId: "new-pool", symbol: "NEXT", precision: 3)
        fixture.presenter.didReceive(chainAsset: asset); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.asset.chainAssetId, asset.chainAssetId)
    }

    func testRewardDetailsWaitForARealCalculator() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.performRewardInfoAction()
        XCTAssertTrue(fixture.router.rewardDetails.isEmpty)
    }

    func testRewardDetailsUseCalculatorForMaxAndAverage() throws {
        let fixture = try PoolPresenterFixture(); let engine = RewardEngineFixture.portion()
        fixture.presenter.didReceive(rewardCalculatorEngine: engine); fixture.presenter.performRewardInfoAction()
        let values = try XCTUnwrap(fixture.router.rewardDetails.last)
        XCTAssertEqual(values.0, engine.calculatorReturn(isCompound: true, period: .year, type: .max()))
        XCTAssertEqual(values.1, engine.calculatorReturn(isCompound: true, period: .year, type: .avg))
    }

    func testRemovedCalculatorCannotOpenStaleRewards() throws {
        let fixture = try PoolPresenterFixture()
        fixture.presenter.didReceive(rewardCalculatorEngine: RewardEngineFixture.portion())
        fixture.presenter.didReceive(rewardCalculatorEngine: nil); fixture.presenter.performRewardInfoAction()
        XCTAssertTrue(fixture.router.rewardDetails.isEmpty)
    }

    func testOpenPoolWithoutNominationsOffersValidatorSelection() throws {
        let fixture = try PoolPresenterFixture(); try fixture.pool(); fixture.presenter.didTapStatusView()
        XCTAssertEqual(fixture.router.validators.count, 1)
        XCTAssertTrue(fixture.router.management.isEmpty)
    }

    func testOpenNominatedPoolOffersManagement() throws {
        let fixture = try PoolPresenterFixture(); try fixture.nominator(nominated: true)
        fixture.presenter.didTapStatusView()
        XCTAssertEqual(fixture.router.management.count, 1); XCTAssertTrue(fixture.router.validators.isEmpty)
    }

    func testBlockedPoolStatusCannotOpenSelectionOrManagement() throws {
        let fixture = try PoolPresenterFixture(); try fixture.pool("Blocked"); fixture.presenter.didTapStatusView()
        XCTAssertTrue(fixture.router.validators.isEmpty); XCTAssertTrue(fixture.router.management.isEmpty)
    }

    func testDestroyingPoolStatusCannotOpenSelectionOrManagement() throws {
        let fixture = try PoolPresenterFixture(); try fixture.pool("Destroying"); fixture.presenter.didTapStatusView()
        XCTAssertTrue(fixture.router.validators.isEmpty); XCTAssertTrue(fixture.router.management.isEmpty)
    }

    func testMissingPoolStatusHasNoAction() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.didTapStatusView()
        XCTAssertTrue(fixture.router.validators.isEmpty); XCTAssertTrue(fixture.router.management.isEmpty)
    }

    func testCreateWalletRoutesThroughAccountManagementBoundary() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.showAddNewWallet()
        XCTAssertEqual(fixture.router.accountActions, ["create"])
    }

    func testBackupWalletRoutesThroughAccountManagementBoundary() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.showImportGoogle()
        XCTAssertEqual(fixture.router.accountActions, ["backup"])
    }

    func testPreinstalledWalletRoutesThroughAccountManagementBoundary() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.showGetPreinstalledWallet()
        XCTAssertEqual(fixture.router.accountActions, ["preinstalled"])
    }
}
