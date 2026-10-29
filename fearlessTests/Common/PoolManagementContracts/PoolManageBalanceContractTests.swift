import BigInt
import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class PoolManageBalanceContractTests: XCTestCase {
    func testRealScreenLoadsPresenterAndConnectsItsInteractorOnce() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertTrue(fixture.interactor.output === fixture.presenter)
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testAccountBalanceUpdatesUseAssetPrecisionAndReplaceEarlierDisplay() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.interactor.output?.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 1234)))
        XCTAssertTrue(fixture.root.balanceView.valueTop.text?.contains("12.34") == true)
        XCTAssertTrue(fixture.root.balanceView.valueTop.text?.contains("POOL") == true)
        fixture.interactor.output?.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 5678)))
        XCTAssertTrue(fixture.root.balanceView.valueTop.text?.contains("56.78") == true)
        XCTAssertFalse(fixture.root.balanceView.valueTop.text?.contains("12.34") == true)
    }

    func testAccountBalanceFailureLogsAndPreservesLastKnownValue() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 1234)))
        let previous = fixture.root.balanceView.valueTop.text
        let failure = NSError(domain: "pool-management", code: 17)
        fixture.presenter.didReceiveAccountInfo(result: .failure(failure))
        XCTAssertEqual(fixture.root.balanceView.valueTop.text, previous)
        XCTAssertEqual(fixture.logger.errors, [failure.localizedDescription])
    }

    func testMemberPointsRenderTotalAndEnableStakeActionsWithoutAnEra() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(stakeInfo: try fixture.member())
        XCTAssertTrue(fixture.root.totalStakeLabel.attributedText?.string.contains("12.34") == true)
        XCTAssertFalse(fixture.root.stakeMoreButton.isHidden)
        XCTAssertFalse(fixture.root.unstakeButton.isHidden)
        fixture.presenter.didReceive(stakeInfo: try fixture.member(points: "0", chunks: []))
        XCTAssertTrue(fixture.root.stakeMoreButton.isHidden)
        XCTAssertTrue(fixture.root.unstakeButton.isHidden)
    }

    func testMemberAndEraArrivalOrdersProduceTheSameMatureAndPendingAmounts() throws {
        let first = try PoolManageScreenFixture()
        first.presenter.didReceive(stakeInfo: try first.member())
        first.era()
        let second = try PoolManageScreenFixture()
        second.era()
        second.presenter.didReceive(stakeInfo: try second.member())
        XCTAssertEqual(first.root.unstakingView.valueTop.text, second.root.unstakingView.valueTop.text)
        XCTAssertEqual(first.root.redeemView.subtitle, second.root.redeemView.subtitle)
        XCTAssertTrue(first.root.unstakingView.valueTop.text?.contains("4") == true)
        XCTAssertTrue(first.root.redeemView.subtitle?.contains("3") == true)
        XCTAssertFalse(first.root.redeemView.isHidden)
    }

    func testAdvancingEraMovesNewlyMaturedChunksIntoRedeemableDisplay() throws {
        let fixture = try PoolManageScreenFixture()
        try fixture.participating()
        let previous = fixture.root.redeemView.subtitle
        fixture.era(8)
        XCTAssertNotEqual(fixture.root.redeemView.subtitle, previous)
        XCTAssertTrue(fixture.root.redeemView.subtitle?.contains("7") == true)
        XCTAssertTrue(fixture.root.unstakingView.valueTop.text?.contains("0") == true)
    }

    func testRedeemRowDisappearsWhenTheLatestMemberHasNoRedeemableFunds() throws {
        for missingMember in [false, true] {
            let fixture = try PoolManageScreenFixture()
            try fixture.participating()
            XCTAssertFalse(fixture.root.redeemView.isHidden)
            let replacement: StakingPoolMember? = missingMember ? nil : try fixture.member(chunks: [])
            fixture.presenter.didReceive(stakeInfo: replacement)
            XCTAssertTrue(
                fixture.root.redeemView.isHidden,
                "A completed redemption or removed membership must clear the previous redeem amount"
            )
            XCTAssertNil(fixture.root.redeemView.subtitle)
        }
    }

    func testPendingRewardsDisplayClearsForZeroAndMissingUpdates() throws {
        let fixture = try PoolManageScreenFixture()
        for replacement: BigUInt? in [0, nil] {
            fixture.presenter.didReceive(pendingRewards: 56)
            XCTAssertFalse(fixture.root.claimView.isHidden)
            XCTAssertTrue(fixture.root.claimView.subtitle?.contains("0.56") == true)
            fixture.presenter.didReceive(pendingRewards: replacement)
            XCTAssertTrue(fixture.root.claimView.isHidden)
            XCTAssertNil(fixture.root.claimView.subtitle)
        }
    }

    func testOtherRewardInputsCannotReplaceAuthoritativePendingRewards() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(pendingRewards: 56)
        let previous = fixture.root.claimView.subtitle
        fixture.presenter.didReceive(poolAccountInfo: AccountInfo(ethBalance: 999_999))
        fixture.presenter.didReceive(existentialDepositResult: .success(500))
        fixture.presenter.didReceive(poolRewards: nil)
        XCTAssertEqual(fixture.root.claimView.subtitle, previous)
        XCTAssertFalse(fixture.root.claimView.isHidden)
    }

    func testRedeemDelayRequiresDurationEraAndAnUnmaturedChunk() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(stakeInfo: try fixture.member(chunks: [(8, "400")]))
        XCTAssertTrue(fixture.root.reedeemDelayView.isHidden)
        fixture.era()
        XCTAssertTrue(fixture.root.reedeemDelayView.isHidden)
        fixture.presenter.didReceive(stakingDuration: StakingDuration(session: 600, era: 3600, unlocking: 7200))
        XCTAssertFalse(fixture.root.reedeemDelayView.isHidden)
        XCTAssertFalse(fixture.root.reedeemDelayView.valueLabel.text?.isEmpty ?? true)
        fixture.era(8)
        XCTAssertTrue(fixture.root.reedeemDelayView.isHidden)
    }

    func testAlreadyMaturedChunksDoNotHideTheNextPendingRedemptionDelay() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.era()
        fixture.presenter.didReceive(stakingDuration: StakingDuration(session: 600, era: 3600, unlocking: 7200))
        fixture.presenter.didReceive(stakeInfo: try fixture.member(chunks: [(8, "400")]))
        let expectedDelay = try XCTUnwrap(fixture.root.reedeemDelayView.valueLabel.text)
        XCTAssertFalse(expectedDelay.isEmpty)
        fixture.presenter.didReceive(stakeInfo: try fixture.member())
        XCTAssertFalse(
            fixture.root.reedeemDelayView.isHidden,
            "The era-eight pending chunk still has the same wait after adding matured chunks"
        )
        XCTAssertEqual(fixture.root.reedeemDelayView.valueLabel.text, expectedDelay)
        XCTAssertFalse(fixture.root.redeemView.isHidden)
    }
}
