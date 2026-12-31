import Foundation
import XCTest
@testable import fearless

@MainActor
final class PoolManageRoutingContractTests: XCTestCase {
    func testCloseControlDismissesTheActualScreen() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.root.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.router.dismissals, 1)
        XCTAssertTrue(fixture.router.dismissedView === fixture.view)
    }

    func testPoolActionsRouteTheExactAssetWalletAndScreen() throws {
        let fixture = try PoolManageScreenFixture()
        try fixture.participating()
        fixture.root.stakeMoreButton.sendActions(for: .touchUpInside)
        fixture.root.unstakeButton.sendActions(for: .touchUpInside)
        try XCTUnwrap(fixture.root.redeemView.actionButton).sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.router.routes.map(\.kind), ["stake", "unstake", "redeem"])
        for route in fixture.router.routes {
            XCTAssertEqual(route.asset.chain.chainId, fixture.asset.chain.chainId)
            XCTAssertEqual(route.asset.asset.id, fixture.asset.asset.id)
            XCTAssertEqual(route.wallet.metaId, fixture.wallet.metaId)
            XCTAssertTrue(route.view === fixture.view)
        }
    }

    func testClaimUsesLatestNonzeroPendingRewardsAndStopsAfterTheyAreCleared() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didTapClaimButton()
        XCTAssertTrue(fixture.router.claimAmounts.isEmpty)
        fixture.presenter.didReceive(pendingRewards: 56)
        try XCTUnwrap(fixture.root.claimView.actionButton).sendActions(for: .touchUpInside)
        fixture.presenter.didReceive(pendingRewards: 78)
        try XCTUnwrap(fixture.root.claimView.actionButton).sendActions(for: .touchUpInside)
        XCTAssertEqual(
            fixture.router.claimAmounts,
            [Decimal(string: "0.56"), Decimal(string: "0.78")].compactMap { $0 }
        )
        fixture.presenter.didReceive(pendingRewards: 0)
        fixture.presenter.didTapClaimButton()
        fixture.presenter.didReceive(pendingRewards: nil)
        fixture.presenter.didTapClaimButton()
        XCTAssertEqual(fixture.router.claimAmounts.count, 2)
    }

    func testValidatorSelectionCarriesMembershipPoolAmountAndSelectedWalletPayout() throws {
        let fixture = try PoolManageScreenFixture()
        try fixture.participating()
        fixture.presenter.didReceive(nomination: nil)
        try XCTUnwrap(fixture.root.selectValidatorsView.actionButton).sendActions(for: .touchUpInside)
        let selection = try XCTUnwrap(fixture.router.selections.first)
        XCTAssertEqual(selection.poolId, 17)
        XCTAssertEqual(selection.state.amount, Decimal(string: "12.34"))
        guard case let .payout(account) = selection.state.rewardDestination else {
            return XCTFail("Expected selected-wallet payout destination")
        }
        XCTAssertEqual(account.accountId, PoolManageScreenFixture.account)
        XCTAssertEqual(fixture.router.routes.map(\.kind), ["validators"])
    }

    func testValidatorSelectionWaitsForMembershipBeforeRouting() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didTapSelectValidators()
        XCTAssertTrue(fixture.router.selections.isEmpty)
        fixture.presenter.didReceive(stakingPool: try fixture.pool())
        fixture.presenter.didTapSelectValidators()
        XCTAssertTrue(fixture.router.selections.isEmpty)
        fixture.presenter.didReceive(stakeInfo: try fixture.member())
        fixture.presenter.didTapSelectValidators()
        XCTAssertEqual(fixture.router.selections.count, 1)
    }

    func testPoolInfoWaitsForPoolAndForwardsSubsequentStatusChangesToItsModule() throws {
        let fixture = try PoolManageScreenFixture(status: .active(era: 7))
        fixture.presenter.didTapPoolInfoName()
        XCTAssertTrue(fixture.router.pools.isEmpty)
        fixture.presenter.didReceive(stakingPool: try fixture.pool())
        fixture.presenter.didTapPoolInfoName()
        XCTAssertEqual(fixture.router.pools.map(\.id), ["17"])
        guard case .active(era: 7)? = fixture.router.poolStatuses.first ?? nil else {
            return XCTFail("Expected initial nomination status")
        }
        fixture.presenter.didChange(status: .inactive(era: 8))
        XCTAssertEqual(fixture.router.infoModule.statuses.count, 1)
        guard case .inactive(era: 8)? = fixture.router.infoModule.statuses.last else {
            return XCTFail("Opened pool info must receive the new status")
        }
    }

    func testOptionsControlPublishesLocalizedChoicesAndRoutesTheirPublicCallbacks() throws {
        let fixture = try PoolManageScreenFixture()
        try fixture.participating()
        fixture.root.optionsButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.router.options.map(\.title), [
            R.string.localizable.poolStakingManagementOptionNominees(preferredLanguages: ["en"]),
            R.string.localizable.stakingPoolInfoTitle(preferredLanguages: ["en"]).capitalized
        ])
        let callback = try XCTUnwrap(fixture.router.optionCallback)
        callback(0)
        callback(1)
        XCTAssertEqual(fixture.router.routes.map(\.kind), ["validators", "info"])
        callback(-1)
        callback(2)
        XCTAssertEqual(fixture.router.routes.count, 2)
    }

    func testRetainedOptionsCallbackDoesNotKeepPresenterOrScreenAlive() throws {
        var router: PoolManageRouter?
        weak var presenter: StakingPoolManagementPresenter?
        weak var view: StakingPoolManagementViewController?
        try autoreleasepool {
            let fixture = try PoolManageScreenFixture()
            fixture.presenter.didTapOptionsButton()
            router = fixture.router
            presenter = fixture.presenter
            view = fixture.view
            XCTAssertNotNil(router?.optionCallback)
        }
        XCTAssertNil(presenter)
        XCTAssertNil(view)
        router?.optionCallback?(0)
        router?.optionCallback?(1)
        XCTAssertTrue(router?.routes.isEmpty == true)
    }
}
