import BigInt
import Foundation
import XCTest
@testable import fearless

final class PoolLocksReadContractTests: LocksContractTestCase {
    func testPoolSeparatesPositionUnlocksAndClaimableRewards() async throws {
        let context = fixture()
        context.pools.pending = 250
        try await context.member(unlocking: [
            ["era": "9", "value": "300"], ["era": "10", "value": "400"],
            ["era": "11", "value": "500"], ["era": "12", "value": "600"]
        ])
        try await context.era()
        let result = try await context.service.fetchNominationPoolLocks(for: LocksContractFixture.account)
        assertLocks(
            result,
            staked: try XCTUnwrap(Decimal(string: "123.45")),
            unstaking: 11,
            redeemable: 7,
            claimable: Decimal(string: "2.5")
        )
        XCTAssertEqual(context.pools.requests.map(\.0), ["pending"])
        XCTAssertEqual(context.pools.requests.first?.1, LocksContractFixture.account)
        let requests = await context.storage.requests
        let member = try XCTUnwrap(requests.compactMap { $0 as? NominationPoolsPoolMembersRequest }.first)
        XCTAssertEqual(member.accountId, LocksContractFixture.account)
        XCTAssertEqual(requests.count, 2)
    }

    func testMissingPoolMemberAndRewardsYieldAnEmptyPosition() async throws {
        let context = fixture()
        try await context.era()
        let result = try await context.service.fetchNominationPoolLocks(for: LocksContractFixture.account)
        assertLocks(result, staked: 0, claimable: 0)
    }

    func testMissingPoolEraKeepsPointsWithoutGuessingUnlockStatus() async throws {
        let context = fixture()
        try await context.member(points: "300", unlocking: [["era": "10", "value": "800"]])
        let result = try await context.service.fetchNominationPoolLocks(for: LocksContractFixture.account)
        assertLocks(result, staked: 3, claimable: 0)
    }

    func testPoolClaimableRewardsUseTheAssetPrecision() async throws {
        let context = fixture(precision: 12)
        context.pools.pending = 1_234_567_890_123
        let result = try await context.service.fetchNominationPoolLocks(for: LocksContractFixture.account)
        assertLocks(result, staked: 0, claimable: Decimal(string: "1.234567890123"))
    }

    func testUnsupportedChainRejectsPoolsBeforeRequestingRewards() async {
        let context = fixture(staking: false)
        do { _ = try await context.service.fetchNominationPoolLocks(for: LocksContractFixture.account)
            XCTFail("Unsupported pools")
        } catch {
            guard case BalanceLocksFetchingError.stakingNotFound = error
            else { return XCTFail("Wrong error: \(error)") }
        }
        let requests = await context.storage.requests
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(context.pools.requests.isEmpty)
    }

    func testPoolMemberFailurePropagates() async {
        let context = fixture()
        await context.storage.fail("NominationPools.PoolMembers")
        await expectStorageFailure {
            _ = try await context.service.fetchNominationPoolLocks(for: LocksContractFixture.account)
        }
    }

    func testPoolEraFailurePropagates() async {
        let context = fixture()
        await context.storage.fail("Staking.CurrentEra")
        await expectStorageFailure {
            _ = try await context.service.fetchNominationPoolLocks(for: LocksContractFixture.account)
        }
    }

    func testPoolRewardOperationFailureIsNotConvertedToZero() async {
        let context = fixture()
        context.pools.failure = LocksProbeError.rewards
        do { _ = try await context.service.fetchNominationPoolLocks(for: LocksContractFixture.account)
            XCTFail("Missing rewards error")
        } catch { XCTAssertEqual(error as? LocksProbeError, .rewards) }
    }
}
