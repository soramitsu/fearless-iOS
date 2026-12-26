import BigInt
import SSFModels
import XCTest
@testable import fearless

final class PoolPresenterStateContractTests: XCTestCase {
    func testSynchronousSetupRetainsDeliveredNominatorState() throws {
        let fixture = try PoolPresenterFixture(load: false)
        let pool = try fixture.model.pool("Open"); let member = try fixture.model.member()
        fixture.interactor.onSetup = { output in
            output.didReceive(stakingPool: pool); output.didReceive(stakeInfo: member)
            output.didReceive(pendingRewards: 56)
        }
        fixture.presenter.didLoad(view: fixture.view); fixture.flush()
        XCTAssertNotNil(fixture.view.nominations.last ?? nil)
    }

    func testNominatorRequiresMemberPoolAndPendingReward() throws {
        let fixture = try PoolPresenterFixture()
        try fixture.pool(); fixture.presenter.didReceive(stakeInfo: try fixture.model.member()); fixture.flush()
        XCTAssertNil(fixture.view.nominations.last ?? nil)
        fixture.presenter.didReceive(pendingRewards: 0); fixture.flush()
        XCTAssertNotNil(fixture.view.nominations.last ?? nil)
    }

    func testRemovedMembershipClearsVisibleNominatorState() throws {
        let fixture = try PoolPresenterFixture(); try fixture.nominator()
        fixture.presenter.didReceive(stakeInfo: nil); fixture.flush()
        XCTAssertNil(fixture.view.nominations.last ?? nil)
    }

    func testMissingPendingRewardReturnsToLoadingState() throws {
        let fixture = try PoolPresenterFixture(); try fixture.nominator()
        fixture.presenter.didReceive(pendingRewards: nil); fixture.flush()
        XCTAssertNil(fixture.view.nominations.last ?? nil)
    }

    func testMissingPoolCannotDisplayPreviousNominatorModel() throws {
        let fixture = try PoolPresenterFixture(); try fixture.nominator()
        fixture.presenter.didReceive(stakingPool: nil); fixture.flush()
        XCTAssertNil(fixture.view.nominations.last ?? nil)
    }

    func testPoolAccountsWaitForPalletIdentity() throws {
        let fixture = try PoolPresenterFixture(); try fixture.pool()
        XCTAssertTrue(fixture.interactor.balanceAccounts.isEmpty)
        XCTAssertTrue(fixture.interactor.nominationAccounts.isEmpty)
    }

    func testPoolAccountsUseIndependentRuntimeDomainPrefixes() throws {
        let fixture = try PoolPresenterFixture(); try fixture.pool()
        let pallet = Data("py/nopls".utf8)
        fixture.presenter.didReceive(palletIdResult: .success(pallet))
        let prefix = Array("modlpy/nopls".utf8)
        let poolId: [UInt8] = [17, 0, 0, 0]
        let suffix = [UInt8](repeating: 0, count: 15)
        XCTAssertEqual(fixture.interactor.nominationAccounts.last, Data(prefix + [0] + poolId + suffix))
        XCTAssertEqual(fixture.interactor.balanceAccounts.last, Data(prefix + [1] + poolId + suffix))
    }

    func testPoolArrivalAfterPalletStillLoadsBothAccounts() throws {
        let fixture = try PoolPresenterFixture()
        fixture.presenter.didReceive(palletIdResult: .success(Data("py/nopls".utf8)))
        XCTAssertTrue(fixture.interactor.nominationAccounts.isEmpty)
        try fixture.pool()
        XCTAssertEqual(fixture.interactor.nominationAccounts.count, 1)
        XCTAssertEqual(fixture.interactor.balanceAccounts.count, 1)
    }

    func testPalletFailureDoesNotDeriveAnAccount() throws {
        let fixture = try PoolPresenterFixture(); try fixture.pool()
        fixture.presenter.didReceive(palletIdResult: .failure(URLError(.cannotDecodeContentData)))
        XCTAssertTrue(fixture.interactor.nominationAccounts.isEmpty)
        XCTAssertTrue(fixture.interactor.balanceAccounts.isEmpty)
    }

    func testNewWalletCannotReusePreviousWalletPercentageBalance() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance(); fixture.presenter.selectAmountPercentage(0.5)
        fixture.presenter.didReceive(wallet: AccountGenerator.generateMetaAccount())
        fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 0)
    }

    func testSameWalletMetadataPreservesCurrentBalance() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance(); fixture.presenter.selectAmountPercentage(0.5)
        fixture.presenter.didReceive(wallet: fixture.model.wallet.replacingName("Renamed"))
        fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 50)
    }

    func testNewAssetCannotReinterpretPreviousRawBalance() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance(); fixture.presenter.selectAmountPercentage(0.5)
        let asset = SendPresenterFixture.chainAsset(chainId: "next-pool", symbol: "NEXT", precision: 3)
        fixture.presenter.didReceive(chainAsset: asset); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 0)
    }

    func testSameAssetRefreshPreservesPercentageBalance() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance(); fixture.presenter.selectAmountPercentage(0.5)
        fixture.presenter.didReceive(chainAsset: fixture.model.asset); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 50)
    }

    func testWalletReplacementInvalidatesPreviousPoolStatusActions() throws {
        let fixture = try PoolPresenterFixture(); try fixture.nominator(nominated: true)
        fixture.presenter.didReceive(wallet: AccountGenerator.generateMetaAccount())
        fixture.flush(); XCTAssertNil(fixture.view.nominations.last ?? nil)
        fixture.presenter.didTapStatusView()
        XCTAssertTrue(fixture.router.management.isEmpty); XCTAssertTrue(fixture.router.validators.isEmpty)
    }

    func testAssetReplacementInvalidatesPreviousPoolStatusActions() throws {
        let fixture = try PoolPresenterFixture(); try fixture.nominator(nominated: true)
        fixture.presenter.didReceive(chainAsset: SendPresenterFixture.chainAsset(
            chainId: "next-pool", symbol: "NEXT", precision: 3
        ))
        fixture.flush(); XCTAssertNil(fixture.view.nominations.last ?? nil)
        fixture.presenter.didTapStatusView()
        XCTAssertTrue(fixture.router.management.isEmpty); XCTAssertTrue(fixture.router.validators.isEmpty)
    }

    func testDifferentAssetOnSameChainCannotReusePreviousBalance() throws {
        let fixture = try PoolPresenterFixture(); fixture.balance(); fixture.presenter.selectAmountPercentage(0.5)
        let asset = SendPresenterFixture.chainAsset(
            chainId: fixture.model.asset.chain.chainId, symbol: "NEXT", precision: 3, assetId: "1"
        )
        fixture.presenter.didReceive(chainAsset: asset); fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 0)
    }

    func testDifferentAssetOnSameChainClearsPreviousPoolStatusAndModel() throws {
        let fixture = try PoolPresenterFixture(); try fixture.nominator(nominated: true)
        let asset = SendPresenterFixture.chainAsset(
            chainId: fixture.model.asset.chain.chainId, symbol: "NEXT", precision: 3, assetId: "1"
        )
        fixture.presenter.didReceive(chainAsset: asset); fixture.flush()
        XCTAssertNil(fixture.view.nominations.last ?? nil)
        fixture.presenter.didTapStatusView()
        XCTAssertTrue(fixture.router.management.isEmpty); XCTAssertTrue(fixture.router.validators.isEmpty)
    }

    func testDifferentAssetClearsPreviousAbsoluteAmount() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.updateAmount(12)
        fixture.presenter.didReceive(chainAsset: SendPresenterFixture.chainAsset(
            chainId: "next-pool", symbol: "NEXT", precision: 3
        ))
        fixture.presenter.didTapStartStaking()
        XCTAssertNil(fixture.router.setups.last?.amount)
    }

    func testDifferentAssetOnSameChainClearsPreviousAbsoluteAmount() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.updateAmount(12)
        fixture.presenter.didReceive(chainAsset: SendPresenterFixture.chainAsset(
            chainId: fixture.model.asset.chain.chainId, symbol: "NEXT", precision: 3, assetId: "1"
        ))
        fixture.presenter.didTapStartStaking()
        XCTAssertNil(fixture.router.setups.last?.amount)
    }

    func testSameAssetRefreshPreservesAbsoluteAmount() throws {
        let fixture = try PoolPresenterFixture(); fixture.presenter.updateAmount(12)
        fixture.presenter.didReceive(chainAsset: fixture.model.asset)
        fixture.presenter.didTapStartStaking()
        XCTAssertEqual(fixture.router.setups.last?.amount, 12)
    }

    func testSameWalletMetadataPreservesExistingPoolManagement() throws {
        let fixture = try PoolPresenterFixture(); try fixture.nominator(nominated: true)
        fixture.presenter.didReceive(wallet: fixture.model.wallet.replacingName("Renamed"))
        fixture.presenter.didTapStatusView()
        XCTAssertEqual(fixture.router.management.count, 1)
    }
}
