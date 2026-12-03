import Foundation
import XCTest
@testable import fearless

@MainActor
final class LocksPresentationContractTests: XCTestCase {
    func testLoadingClearsEveryVisibleSectionAndConnectsTheActualOutput() async throws {
        let f = try LocksPresentationFixture(); await f.ready()
        XCTAssertEqual(f.interactor.setups, 1); XCTAssertTrue(f.interactor.output === f.presenter)
        XCTAssertEqual(f.view.staking.count, 1); XCTAssertNil(f.view.staking[0])
        XCTAssertEqual(f.view.pools.count, 1); XCTAssertNil(f.view.pools[0])
        XCTAssertEqual(Set(f.view.values.keys), ["liquidity", "governance", "crowdloan", "total", "frozen", "blocked"])
        for values in f.view.values.values {
            XCTAssertEqual(values.count, 1); XCTAssertNil(values[0])
        }
    }

    func testCloseDismissesTheSameViewThatWasLoaded() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); f.presenter.didTapCloseButton()
        XCTAssertEqual(f.router.dismissed.count, 1); XCTAssertTrue(f.router.dismissed[0] === f.view)
    }

    func testPartialLockResponsesCannotPublishAnIncompleteTotal() async throws {
        let f = try LocksPresentationFixture(); await f.ready()
        for category in 0 ..< 4 {
            await f.resolve(category); XCTAssertNil(f.amount("total"))
        }
        await f.resolve(4); XCTAssertEqual(f.amount("total"), "55 TOK")
    }

    func testResponseOrderDoesNotChangeTheFinalTotalOrDoubleCountRewards() async throws {
        for order in [[0, 1, 2, 3, 4], [4, 3, 2, 1, 0], [2, 0, 4, 1, 3], [1, 3, 0, 4, 2], [3, 2, 1, 4, 0]] {
            let f = try LocksPresentationFixture(); await f.ready()
            for category in order {
                await f.resolve(category)
            }
            XCTAssertEqual(f.amount("total"), "55 TOK")
            XCTAssertEqual(f.view.values["total"]?.count, 2)
        }
    }

    func testRefreshingOneCategoryReplacesItsContributionToTheTotal() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.resolveAll()
        await f.presenter.didReceiveGovernanceLocks(20)
        XCTAssertEqual(f.amount("governance"), "20 TOK"); XCTAssertEqual(f.amount("total"), "67 TOK")
    }

    func testStakingBalancesKeepActiveUnstakingAndRedeemableAmountsDistinct() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.resolve(0)
        let row = try XCTUnwrap(f.view.staking.last ?? nil)
        XCTAssertEqual(f.amount(row.stakedViewModel), "1 TOK")
        XCTAssertEqual(f.amount(row.unstakingViewModel), "2 TOK")
        XCTAssertEqual(f.amount(row.redeemableViewModel), "3 TOK")
    }

    func testPoolBalancesIncludeClaimableRewardsInTheirOwnRow() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.resolve(1)
        let row = try XCTUnwrap(f.view.pools.last ?? nil)
        XCTAssertEqual(f.amount(row.stakedViewModel), "4 TOK")
        XCTAssertEqual(f.amount(row.unstakingViewModel), "5 TOK")
        XCTAssertEqual(f.amount(row.redeemableViewModel), "6 TOK")
        XCTAssertEqual(f.amount(row.claimableViewModel), "7 TOK")
    }

    func testExplicitlyAbsentLocksResolveTheLoadingTotalToZero() async throws {
        let f = try LocksPresentationFixture(); await f.ready()
        await f.presenter.didReceiveStakingLocks(nil); await f.presenter.didReceiveNominationPoolLocks(nil)
        await f.presenter.didReceiveGovernanceLocks(nil); await f.presenter.didReceiveCrowdloanLocks(nil)
        XCTAssertNil(f.amount("total")); await f.presenter.didReceiveVestingLocks(nil)
        XCTAssertEqual(f.amount("total"), "0 TOK")
    }

    func testFrozenAndBlockedAmountsDoNotChangeTheAggregatedLockCategories() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.resolveAll()
        await f.presenter.didReceiveAssetFrozen(100); await f.presenter.didReceiveAssetBlocked(200)
        XCTAssertEqual(f.amount("frozen"), "100 TOK"); XCTAssertEqual(f.amount("blocked"), "200 TOK")
        XCTAssertEqual(f.amount("total"), "55 TOK"); XCTAssertEqual(f.view.values["total"]?.count, 2)
    }

    func testSimpleLockAmountsRetainHumanTokenPrecision() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); let amount = try XCTUnwrap(Decimal(string: "0.000001"))
        await f.presenter.didReceiveGovernanceLocks(amount); await f.presenter.didReceiveAssetFrozen(amount)
        await f.presenter.didReceiveAssetBlocked(amount)
        XCTAssertEqual(f.amount("governance"), "0.000001 TOK")
        XCTAssertEqual(f.amount("frozen"), "0.000001 TOK"); XCTAssertEqual(f.amount("blocked"), "0.000001 TOK")
    }

    func testPositiveRelayCrowdloanContributionIsVisible() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.presenter.didReceiveCrowdloanLocks(9)
        XCTAssertEqual(f.amount("crowdloan"), "9 TOK")
    }

    func testZeroMissingOrNegativeCrowdloanContributionClearsThePreviousRow() async throws {
        for value: Decimal? in [0, nil, -1] {
            let f = try LocksPresentationFixture(); await f.ready(); await f.presenter.didReceiveCrowdloanLocks(9)
            await f.presenter.didReceiveCrowdloanLocks(value); XCTAssertNil(f.amount("crowdloan"))
        }
    }

    func testParachainDoesNotDisplayRelayCrowdloanContribution() async throws {
        let f = try LocksPresentationFixture(paraId: "2000"); await f.ready(); await f.presenter.didReceiveCrowdloanLocks(9)
        XCTAssertNil(f.amount("crowdloan"))
    }

    func testParachainVestingDisplaysItsAmountWithoutAnAssetHubHint() async throws {
        let f = try LocksPresentationFixture(paraId: "2000"); await f.ready(); await f.presenter.didReceiveVestingLocks(10)
        XCTAssertEqual(f.amount("crowdloan"), "10 TOK")
        XCTAssertEqual(f.view.hints.count, 1); XCTAssertNil(f.view.hints[0])
    }

    func testAssetHubVestingExplainsItsRelayBlockTime() async throws {
        let f = try LocksPresentationFixture(paraId: "1000"); await f.ready(); await f.presenter.didReceiveVestingLocks(10)
        XCTAssertEqual(f.amount("crowdloan"), "10 TOK")
        XCTAssertEqual(f.view.hints, ["Uses Relay Chain block time on Asset Hubs"])
    }

    func testRelayVestingDoesNotReplaceItsCrowdloanRow() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.presenter.didReceiveCrowdloanLocks(9)
        await f.presenter.didReceiveVestingLocks(10)
        XCTAssertEqual(f.amount("crowdloan"), "9 TOK"); XCTAssertTrue(f.view.hints.isEmpty)
    }

    func testStakingErrorClearsThePriorStakingAmountsAndRefreshesTheTotal() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.resolveAll()
        await f.presenter.didReceiveStakingLocksError(error)
        let row = try XCTUnwrap(f.view.staking.last ?? nil)
        XCTAssertEqual(f.amount(row.stakedViewModel), "0 TOK"); XCTAssertEqual(f.amount(row.unstakingViewModel), "0 TOK")
        XCTAssertEqual(f.amount(row.redeemableViewModel), "0 TOK"); XCTAssertEqual(f.amount("total"), "49 TOK")
    }

    func testPoolErrorClearsClaimableRewardsAlongWithLockedAmounts() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.resolveAll()
        await f.presenter.didReceiveNominationPoolLocksError(error)
        let row = try XCTUnwrap(f.view.pools.last ?? nil)
        XCTAssertEqual(f.amount(row.stakedViewModel), "0 TOK"); XCTAssertEqual(f.amount(row.claimableViewModel), "0 TOK")
        XCTAssertEqual(f.amount("total"), "33 TOK")
    }

    func testGovernanceErrorResolvesItsContributionWithoutLeavingAStaleAmount() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.resolveAll()
        await f.presenter.didReceiveGovernanceLocksError(error)
        XCTAssertEqual(f.amount("governance"), "0 TOK"); XCTAssertEqual(f.amount("total"), "47 TOK")
    }

    func testCrowdloanErrorRemovesItsRowAndUpdatesTheTotal() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.resolveAll()
        await f.presenter.didReceiveCrowdloanLocksError(error)
        XCTAssertNil(f.amount("crowdloan")); XCTAssertEqual(f.amount("total"), "46 TOK")
    }

    func testVestingErrorClearsTheParachainVestingAmount() async throws {
        let f = try LocksPresentationFixture(paraId: "2000"); await f.ready(); await f.resolveAll()
        await f.presenter.didReceiveVestingLocksError(error)
        XCTAssertEqual(f.amount("crowdloan"), "0 TOK"); XCTAssertEqual(f.amount("total"), "45 TOK")
    }

    func testFrozenErrorClearsOnlyTheFrozenRow() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.presenter.didReceiveAssetFrozen(11)
        await f.presenter.didReceiveAssetBlocked(22); await f.presenter.didReceiveAssetFrozenError(error)
        XCTAssertEqual(f.amount("frozen"), "0 TOK"); XCTAssertEqual(f.amount("blocked"), "22 TOK")
    }

    func testBlockedErrorClearsOnlyTheBlockedRow() async throws {
        let f = try LocksPresentationFixture(); await f.ready(); await f.presenter.didReceiveAssetFrozen(11)
        await f.presenter.didReceiveAssetBlocked(22); await f.presenter.didReceiveAssetBlockedError(error)
        XCTAssertEqual(f.amount("blocked"), "0 TOK"); XCTAssertEqual(f.amount("frozen"), "11 TOK")
    }

    func testEveryFailedProviderStillAllowsTheTotalToLeaveLoading() async throws {
        let f = try LocksPresentationFixture(); await f.ready()
        await f.presenter.didReceiveStakingLocksError(error); await f.presenter.didReceiveNominationPoolLocksError(error)
        await f.presenter.didReceiveGovernanceLocksError(error); await f.presenter.didReceiveCrowdloanLocksError(error)
        XCTAssertNil(f.amount("total")); await f.presenter.didReceiveVestingLocksError(error)
        XCTAssertEqual(f.amount("total"), "0 TOK")
    }

    private var error: Error {
        NSError(domain: "LocksProvider", code: 17)
    }
}
