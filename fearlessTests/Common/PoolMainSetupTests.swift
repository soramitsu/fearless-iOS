import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class PoolMainSetupTests: XCTestCase {
    func testPublishesCurrentAssetAndClearsOldSections() throws {
        let fixture = try PoolMainFixture()
        XCTAssertEqual(fixture.output.assets.map(\.chainAssetId), [fixture.asset.chainAssetId])
        XCTAssertEqual(fixture.output.members.count, 1); XCTAssertNil(fixture.output.members[0])
        XCTAssertNil(fixture.output.pools[0]); XCTAssertNil(fixture.output.poolBalances[0])
    }

    func testStartsRewardServiceAndFetchesCalculatorOnce() throws {
        let fixture = try PoolMainFixture()
        XCTAssertEqual(fixture.reward.setups, 1); XCTAssertEqual(fixture.reward.fetches, 1)
    }

    func testFetchesMemberOnceAtSetup() throws {
        let fixture = try PoolMainFixture()
        XCTAssertEqual(fixture.operations.requests.filter { $0.0 == "member" }.count, 1)
    }

    func testSubscribesSelectedAccountToBothBalanceAndPool() throws {
        let fixture = try PoolMainFixture()
        XCTAssertEqual(fixture.subscriptions.subscriptions.count, 1)
        XCTAssertEqual(fixture.poolUpdating.accounts, [fixture.account])
        XCTAssertEqual(
            fixture.local.requests.filter { $0.kind == "PoolMember" }.map(\.account),
            [fixture.account]
        )
    }

    func testNetworkLimitsKeepEachDistinctField() throws {
        let fixture = try PoolMainFixture(); fixture.execute()
        let value = try XCTUnwrap(fixture.output.networks.last)
        XCTAssertEqual(value.minJoinBond, 200); XCTAssertEqual(value.minCreateBond, 500)
        XCTAssertEqual(value.existingPoolsCount, 11); XCTAssertEqual(value.possiblePoolsCount, 30)
        XCTAssertEqual(value.maxMembersInPool, 9); XCTAssertEqual(value.maxPoolsMembers, 70)
    }

    func testUnavailableNetworkFieldDoesNotEraseOtherLimits() throws {
        let fixture = try PoolMainFixture(start: false)
        fixture.operations.failures["join"] = fixture.failure; fixture.interactor
            .setup(with: fixture.output); fixture.execute()
        let value = try XCTUnwrap(fixture.output.networks.last)
        XCTAssertNil(value.minJoinBond); XCTAssertEqual(value.minCreateBond, 500)
        XCTAssertEqual(value.possiblePoolsCount, 30)
    }

    func testRewardDeliveryUsesMainThread() throws {
        let fixture = try PoolMainFixture(); fixture.execute()
        XCTAssertTrue(fixture.output.engines.contains { $0 != nil })
        XCTAssertTrue(fixture.output.rewardThreads.allSatisfy { $0 })
    }

    func testRewardFailureDeliversUnavailableEstimate() throws {
        let fixture = try PoolMainFixture(start: false)
        fixture.reward.failure = fixture.failure; fixture.interactor.setup(with: fixture.output); fixture
            .execute()
        XCTAssertTrue(fixture.output.engines.allSatisfy { $0 == nil })
    }

    func testPendingRewardsAreDeliveredWithoutUnitConversion() throws {
        let fixture = try PoolMainFixture(); fixture.execute()
        XCTAssertEqual(fixture.output.pending, [19])
    }

    func testPendingFailureIsReported() throws {
        let fixture = try PoolMainFixture(start: false)
        fixture.operations.failures["pending"] = fixture.failure; fixture.interactor
            .setup(with: fixture.output); fixture.execute()
        XCTAssertEqual((fixture.output.pendingErrors.last as NSError?)?.code, 71)
    }

    func testStakeFailureIsReported() throws {
        let fixture = try PoolMainFixture(start: false)
        fixture.operations.failures["member"] = fixture.failure; fixture.interactor
            .setup(with: fixture.output); fixture.execute()
        XCTAssertEqual(fixture.failureCount("member"), 1)
    }

    func testEraSnapshotStartsCountdown() throws {
        let fixture = try PoolMainFixture(); fixture.execute()
        XCTAssertEqual(fixture.output.stakers.last?.activeEra, 9)
        XCTAssertEqual(try fixture.output.countdowns.last?.get().activeEra, 3)
    }

    func testEraFailureIsReportedWithoutCountdown() throws {
        let fixture = try PoolMainFixture(start: false)
        fixture.era.failure = fixture.failure; fixture.interactor.setup(with: fixture.output); fixture
            .execute()
        XCTAssertEqual(fixture.failureCount("era"), 1); XCTAssertTrue(fixture.countdown.operations.isEmpty)
    }

    func testCountdownRequiresRuntime() throws {
        let fixture = try PoolMainFixture(); fixture.registry.hasRuntime = false
        fixture.interactor.fetchEraCompletionTime()
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.countdowns.last).get())
    }

    func testCountdownRequiresConnection() throws {
        let fixture = try PoolMainFixture(); fixture.registry.hasConnection = false
        fixture.interactor.fetchEraCompletionTime()
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.countdowns.last).get())
    }

    func testCountdownFailureIsReported() throws {
        let fixture = try PoolMainFixture(); fixture.countdown.failure = fixture.failure
        fixture.interactor.fetchEraCompletionTime(); fixture.execute()
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.countdowns.last).get())
    }

    func testExpansionPersistsBothStates() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.saveNetworkInfoViewExpansion(isExpanded: true)
        XCTAssertTrue(fixture.preferences.stakingNetworkExpansion)
        fixture.interactor.saveNetworkInfoViewExpansion(isExpanded: false)
        XCTAssertFalse(fixture.preferences.stakingNetworkExpansion)
    }

    func testPoolBalanceUsesRequestedAccount() throws {
        let fixture = try PoolMainFixture(); let stash = Data(repeating: 8, count: 32)
        fixture.interactor.fetchPoolBalance(poolRewardAccountId: stash); fixture.execute()
        XCTAssertEqual(fixture.accountFactory.accounts, [stash])
        XCTAssertEqual(fixture.output.poolBalances.last??.data.free, 321)
    }

    func testPoolBalanceFailureClearsValue() throws {
        let fixture = try PoolMainFixture(); fixture.accountFactory.failure = fixture.failure
        fixture.interactor.fetchPoolBalance(poolRewardAccountId: fixture.account); fixture.execute()
        XCTAssertNil(fixture.output.poolBalances.last ?? nil)
    }

    func testNominationSetupUsesPoolStash() throws {
        let fixture = try PoolMainFixture(); let stash = Data(repeating: 8, count: 32)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: stash)
        XCTAssertEqual(fixture.accountUpdating.accounts, [stash])
        XCTAssertEqual(fixture.local.requests.last?.account, stash)
    }

    func testNominationSetupFailureIsReported() throws {
        let fixture = try PoolMainFixture(); fixture.accountUpdating.failure = fixture.failure
        fixture.interactor.fetchPoolNomination(poolStashAccountId: fixture.account)
        XCTAssertEqual(fixture.failureCount("nomination"), 1)
    }
}
