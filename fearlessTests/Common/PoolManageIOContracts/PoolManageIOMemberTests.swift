import BigInt
import RobinHood
import XCTest
@testable import fearless

@MainActor
final class PoolManageIOMemberTests: XCTestCase {
    func testRealSubscriptionDeliversTheLatestMemberAndRequestsOnlyItsPool() throws {
        let fixture = try PoolManageIOFixture()
        let first = try PoolManageIOModels.member(pool: 17)
        let latest = try PoolManageIOModels.member(pool: 18)
        let update = try XCTUnwrap(fixture.local.poolMember.update)
        update([
            .insert(newItem: DecodedPoolMember(identifier: "member", item: first)),
            .update(newItem: DecodedPoolMember(identifier: "member", item: latest))
        ])
        fixture.flush()
        XCTAssertEqual(fixture.output.members, [latest])
        XCTAssertEqual(fixture.operations.poolIds, ["18", "18"])
    }

    func testRealSubscriptionDeletionPublishesAbsentMembershipWithoutANewFetch() throws {
        let fixture = try PoolManageIOFixture()
        let update = try XCTUnwrap(fixture.local.poolMember.update)
        update([.insert(newItem: DecodedPoolMember(identifier: "member", item: try PoolManageIOModels.member()))])
        fixture.flush()
        update([.delete(deletedIdentifier: "member")])
        fixture.flush()
        XCTAssertEqual(fixture.output.members.count, 2)
        XCTAssertNil(fixture.output.members[1])
        XCTAssertEqual(fixture.operations.poolIds, ["17", "17"])
    }

    func testRetainedSubscriptionCallbackDoesNotKeepTheInteractorAlive() throws {
        let fixture = try PoolManageIOFixture()
        let update = try XCTUnwrap(fixture.local.poolMember.update)
        weak var released = fixture.interactor
        fixture.interactor = nil
        XCTAssertNil(released)
        update([.insert(newItem: DecodedPoolMember(identifier: "member", item: try PoolManageIOModels.member()))])
        fixture.flush()
        XCTAssertTrue(fixture.output.members.isEmpty)
        XCTAssertTrue(fixture.operations.poolIds.isEmpty)
    }

    func testCurrentMemberLoadsPoolAndRewardsAndDeliversOnMain() throws {
        let fixture = try PoolManageIOFixture()
        fixture.operations.pool = try PoolManageIOModels.pool()
        fixture.operations.rewards = try PoolManageIOModels.rewards()
        let member = try PoolManageIOModels.member()
        fixture.member(.success(member))
        fixture.execute()
        XCTAssertEqual(fixture.operations.poolIds, ["17", "17"])
        XCTAssertEqual(fixture.output.members, [member])
        XCTAssertEqual(fixture.output.pools.last??.id, "17")
        XCTAssertEqual(fixture.output.rewards.last??.totalRewardsClaimed, 3)
        XCTAssertFalse(fixture.output.mainDeliveries.isEmpty)
        XCTAssertTrue(fixture.output.mainDeliveries.allSatisfy { $0 })
    }

    func testSubscriptionFailureReportsMembershipErrorWithoutFetchingPool() throws {
        let fixture = try PoolManageIOFixture()
        let failure = try XCTUnwrap(fixture.local.poolMember.failure)
        failure(fixture.failure)
        fixture.flush()
        XCTAssertEqual(fixture.output.memberErrors, [fixture.failure])
        XCTAssertTrue(fixture.operations.poolIds.isEmpty)
    }

    func testMissingPoolAndRewardsAreDeliveredWithoutBeingFailures() throws {
        let fixture = try PoolManageIOFixture()
        fixture.member(.success(try PoolManageIOModels.member()))
        fixture.execute()
        XCTAssertEqual(fixture.output.pools.count, 1)
        XCTAssertNil(fixture.output.pools[0])
        XCTAssertEqual(fixture.output.rewards.count, 1)
        XCTAssertNil(fixture.output.rewards[0])
        XCTAssertTrue(fixture.output.rewardErrors.isEmpty)
    }

    func testRewardFailureIsReportedWithoutSuppressingPoolInfo() throws {
        let fixture = try PoolManageIOFixture()
        fixture.operations.pool = try PoolManageIOModels.pool()
        fixture.operations.failures["rewards"] = fixture.failure
        fixture.member(.success(try PoolManageIOModels.member()))
        fixture.execute()
        XCTAssertEqual(fixture.output.rewardErrors, [fixture.failure])
        XCTAssertTrue(fixture.output.rewards.isEmpty)
        XCTAssertEqual(fixture.output.pools.last??.id, "17")
    }

    func testPoolFailureIsReportedInsteadOfLeavingItsConsumerWaiting() throws {
        let fixture = try PoolManageIOFixture()
        fixture.operations.failures["pool"] = fixture.failure
        fixture.member(.success(try PoolManageIOModels.member()))
        fixture.execute()
        XCTAssertEqual(fixture.output.errors, [fixture.failure])
        XCTAssertTrue(fixture.output.pools.isEmpty)
    }

    func testForeignMemberAccountCannotRequestOrPublishAPool() throws {
        let fixture = try PoolManageIOFixture()
        fixture.member(.success(try PoolManageIOModels.member()), account: Data(repeating: 9, count: 32))
        fixture.flush()
        XCTAssertTrue(fixture.operations.poolIds.isEmpty)
        XCTAssertTrue(fixture.output.members.isEmpty)
        fixture.member(.success(try PoolManageIOModels.member()))
        fixture.flush()
        XCTAssertEqual(fixture.output.members.count, 1)
    }

    func testForeignMemberChainCannotReportErrorsToTheCurrentScreen() throws {
        let fixture = try PoolManageIOFixture()
        fixture.member(.failure(fixture.failure), chain: fixture.other.chain.chainId)
        fixture.flush()
        XCTAssertTrue(fixture.output.memberErrors.isEmpty)
        fixture.member(.failure(fixture.failure))
        fixture.flush()
        XCTAssertEqual(fixture.output.memberErrors, [fixture.failure])
    }

    func testMembershipRemovalClearsPreviouslyDeliveredPoolAndRewards() throws {
        let fixture = try PoolManageIOFixture()
        fixture.operations.pool = try PoolManageIOModels.pool()
        fixture.operations.rewards = try PoolManageIOModels.rewards()
        fixture.member(.success(try PoolManageIOModels.member()))
        fixture.execute()
        fixture.member(.success(nil))
        fixture.flush()
        XCTAssertEqual(fixture.output.members.count, 2)
        XCTAssertNil(fixture.output.members[1])
        XCTAssertEqual(fixture.output.pools.count, 2)
        XCTAssertNil(fixture.output.pools.last ?? nil)
        XCTAssertEqual(fixture.output.rewards.count, 2)
        XCTAssertNil(fixture.output.rewards.last ?? nil)
    }

    func testOldPoolCompletionCannotReplaceNewMembershipPool() throws {
        let fixture = try PoolManageIOFixture()
        fixture.member(.success(try PoolManageIOModels.member(pool: 17)))
        fixture.member(.success(try PoolManageIOModels.member(pool: 18)))
        try fixture.finishPool(1, .success(PoolManageIOModels.pool("18")))
        try fixture.finishPool(0, .success(PoolManageIOModels.pool("17")))
        XCTAssertEqual(fixture.output.pools.compactMap { $0?.id }, ["18"])
    }

    func testOldRewardsCompletionCannotReplaceNewMembershipRewards() throws {
        let fixture = try PoolManageIOFixture()
        fixture.member(.success(try PoolManageIOModels.member(pool: 17)))
        fixture.member(.success(try PoolManageIOModels.member(pool: 18)))
        try fixture.finishRewards(1, .success(PoolManageIOModels.rewards("8")))
        try fixture.finishRewards(0, .success(PoolManageIOModels.rewards("3")))
        XCTAssertEqual(fixture.output.rewards.compactMap { $0?.totalRewardsClaimed }, [8])
    }

    func testOldRewardFailureCannotReportAgainstNewMembership() throws {
        let fixture = try PoolManageIOFixture()
        fixture.member(.success(try PoolManageIOModels.member(pool: 17)))
        fixture.member(.success(try PoolManageIOModels.member(pool: 18)))
        try fixture.finishRewards(1, .success(PoolManageIOModels.rewards("8")))
        try fixture.finishRewards(0, .failure(fixture.failure))
        XCTAssertTrue(fixture.output.rewardErrors.isEmpty)
        XCTAssertEqual(fixture.output.rewards.last??.totalRewardsClaimed, 8)
    }

    func testRemovedMembershipCannotBeRevivedByHeldPoolCompletion() throws {
        let fixture = try PoolManageIOFixture()
        fixture.member(.success(try PoolManageIOModels.member()))
        fixture.member(.success(nil))
        fixture.flush()
        let count = fixture.output.pools.count
        try fixture.finishPool(0, .success(PoolManageIOModels.pool()))
        XCTAssertEqual(fixture.output.pools.count, count)
        XCTAssertNil(fixture.output.pools.last ?? nil)
    }

    func testReleasedInteractorCannotReceiveHeldPoolCompletion() throws {
        let fixture = try PoolManageIOFixture()
        fixture.member(.success(try PoolManageIOModels.member()))
        fixture.flush()
        weak var released = fixture.interactor
        fixture.interactor = nil
        XCTAssertNil(released)
        try fixture.finishPool(0, .success(PoolManageIOModels.pool()))
        XCTAssertTrue(fixture.output.pools.isEmpty)
    }
}
