@testable import fearless
import BigInt
import SSFUtils
import XCTest

final class PoolRewardsOperationTests: XCTestCase {
    func testPendingRewardsUsesRuntimeCallAndExactAccount() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.engine.response = "0x01000000000000000100000000000000"
        XCTAssertEqual(
            try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account)), (BigUInt(1) << 64) + 1
        )
        XCTAssertEqual(fixture.registry.engine.method, RPCMethod.stateCall)
        XCTAssertEqual(fixture.registry.engine.parameters, [
            RuntimeCallPath.nominationPoolsPendingRewards.rawValue, fixture.account.toHex(includePrefix: true)
        ])
    }

    func testPendingRewardsPreservesUInt128Maximum() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.engine.response = "0x" + String(repeating: "ff", count: 16)
        XCTAssertEqual(
            try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account)),
            (BigUInt(1) << 128) - 1
        )
    }

    func testMissingPendingRewardsResponseMeansZero() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertEqual(
            try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account)), BigUInt.zero
        )
    }

    func testZeroPendingRewardsDecodesExactly() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.engine.response = "0x" + String(repeating: "00", count: 16)
        XCTAssertEqual(
            try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account)), BigUInt.zero
        )
    }

    func testMalformedPendingRewardsHexIsAnError() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.engine.response = "not-hex"
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account)))
    }

    func testTruncatedPendingRewardsIsAnError() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.engine.response = "0x01"
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account)))
    }

    func testPendingRewardsRPCFailurePropagates() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.engine.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account))) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }

    func testPendingRewardsRuntimeFailurePropagates() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.engine.response = "0x" + String(repeating: "00", count: 16)
        fixture.registry.runtime.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account))) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }

    func testRewardCountersPreserveRawValuesAndPoolId() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.stakingPoolRewards, value: [
            "lastRecordedRewardCounter": "123456789012345678901234567890",
            "lastRecordedTotalPayouts": "900",
            "totalRewardsClaimed": "250"
        ])
        let rewards = try XCTUnwrap(fixture.execute(fixture.factory.fetchPoolRewardsOperation(poolId: "17")))
        XCTAssertEqual(rewards.lastRecordedRewardCounter, BigUInt("123456789012345678901234567890"))
        XCTAssertEqual(rewards.lastRecordedTotalPayouts, 900)
        XCTAssertEqual(rewards.totalRewardsClaimed, 250)
        XCTAssertEqual(fixture.storage.stringParameters["RewardPools"], ["17"])
    }

    func testMissingRewardCountersRemainNil() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchPoolRewardsOperation(poolId: "17")))
    }

    func testInvalidRewardCounterIsAnError() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.stakingPoolRewards, value: [
            "lastRecordedRewardCounter": "bad", "lastRecordedTotalPayouts": "900", "totalRewardsClaimed": "250"
        ])
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchPoolRewardsOperation(poolId: "17")))
    }
}
