import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class PoolMainOwnershipTests: XCTestCase {
    func testOldMinimumSuccessIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture(); let old = try XCTUnwrap(fixture.minimum.completions.first)
        fixture.interactor.updateWithChainAsset(fixture.other); old(.success(10)); fixture.flush()
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    func testOldMinimumErrorIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture(); let old = try XCTUnwrap(fixture.minimum.completions.first)
        fixture.interactor.updateWithChainAsset(fixture.other); old(.failure(fixture.failure)); fixture
            .flush()
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    func testCurrentMinimumIsDelivered() throws {
        let fixture = try PoolMainFixture()
        fixture.minimum.completions[0](.success(12)); fixture.flush()
        XCTAssertEqual(try fixture.output.minimums.last?.get(), 12)
    }

    func testQueuedMemberDeliveryIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handlePoolMember(
            result: .success(try fixture.member()),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        )
        fixture.interactor.updateWithChainAsset(fixture.other); let count = fixture.output.members
            .count; fixture.flush()
        XCTAssertEqual(fixture.output.members.count, count)
    }

    func testQueuedMemberFailureIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handlePoolMember(
            result: .failure(fixture.failure),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        )
        fixture.interactor.updateWithChainAsset(fixture.other); fixture
            .flush(); XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testOldPoolBalanceIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture(); fixture.interactor
            .fetchPoolBalance(poolRewardAccountId: fixture.account)
        let old = try XCTUnwrap(fixture.accountFactory.operations.last)
        fixture.interactor.updateWithChainAsset(fixture.other); let count = fixture.output.poolBalances.count
        fixture.manager.finish(old, result: .success(AccountInfo(ethBalance: 999))); fixture.flush()
        XCTAssertEqual(fixture.output.poolBalances.count, count)
    }

    func testOldRewardCalculatorIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture(); let old = try XCTUnwrap(fixture.reward.operations.first)
        fixture.interactor.updateWithChainAsset(fixture.other); let count = fixture.output.engines.count
        fixture.manager.finish(old, result: .success(fixture.reward.engine)); fixture.flush()
        XCTAssertEqual(fixture.output.engines.count, count)
    }

    func testOldCountdownIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture(); fixture.interactor.fetchEraCompletionTime()
        let old = try XCTUnwrap(fixture.countdown.operations.last)
        fixture.interactor.updateWithChainAsset(fixture.other)
        fixture.manager.finish(old, result: .success(PoolMainCountdown.value)); fixture.flush()
        XCTAssertTrue(fixture.output.countdowns.isEmpty)
    }

    func testOldCountdownErrorIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture(); fixture.interactor.fetchEraCompletionTime()
        let old = try XCTUnwrap(fixture.countdown.operations.last)
        fixture.interactor.updateWithChainAsset(fixture.other)
        fixture.manager.finish(old, result: .failure(fixture.failure)); fixture.flush()
        XCTAssertTrue(fixture.output.countdowns.isEmpty)
    }

    func testOldMemberOperationIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture()
        let old = try XCTUnwrap(
            fixture.operations.operations["member"]?
                .first as? BaseOperation<StakingPoolMember?>
        )
        fixture.interactor.updateWithChainAsset(fixture.other); let count = fixture.output.members.count
        fixture.manager.finish(old, result: .success(try fixture.member())); fixture.flush()
        XCTAssertEqual(fixture.output.members.count, count)
    }

    func testOldPendingOperationIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture()
        let old = try XCTUnwrap(fixture.operations.operations["pending"]?.first as? BaseOperation<BigUInt?>)
        fixture.interactor.updateWithChainAsset(fixture.other); let count = fixture.output.pending.count
        fixture.manager.finish(old, result: .success(88)); fixture.flush()
        XCTAssertEqual(fixture.output.pending.count, count)
    }

    func testOldPoolOperationIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handlePoolMember(
            result: .success(try fixture.member()),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        ); fixture.flush()
        let old = try XCTUnwrap(fixture.operations.operations["pool"]?.first as? BaseOperation<StakingPool?>)
        fixture.interactor.updateWithChainAsset(fixture.other); let count = fixture.output.pools.count
        fixture.manager.finish(old, result: .success(nil)); fixture.flush()
        XCTAssertEqual(fixture.output.pools.count, count)
    }

    func testOldPoolRewardsOperationIsRejectedAfterChainChange() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handlePoolMember(
            result: .success(try fixture.member()),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        ); fixture.flush()
        let old = try XCTUnwrap(
            fixture.operations.operations["rewards"]?
                .first as? BaseOperation<StakingPoolRewards?>
        )
        fixture.interactor.updateWithChainAsset(fixture.other); let count = fixture.output.rewards.count
        fixture.manager.finish(old, result: .success(nil)); fixture.flush()
        XCTAssertEqual(fixture.output.rewards.count, count)
    }
}
