@testable import fearless
import BigInt
import XCTest

final class PoolMemberOperationTests: XCTestCase {
    func testMemberFetchPreservesAccountIdAndRawPoints() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.stakingPoolMembers, value: fixture.member())
        let member = try XCTUnwrap(fixture.execute(fixture.factory.fetchStakingPoolMembers(accountId: fixture.account)))
        XCTAssertEqual(member.poolId.value, 17)
        XCTAssertEqual(member.points, BigUInt("123456789012345678901234567890"))
        XCTAssertEqual(member.lastRecordedRewardCounter, 19)
        XCTAssertEqual(fixture.storage.accountParameters, [fixture.account])
    }

    func testMemberUnlocksExactlyAtTheirEraAndKeepsFutureOrder() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.stakingPoolMembers, value: fixture.member(unbonding: [
            ["era": "8", "value": "80"],
            ["era": "4", "value": "40"],
            ["era": "7", "value": "70"],
            ["era": "6", "value": "60"]
        ]))
        let member = try XCTUnwrap(fixture.execute(fixture.factory.fetchStakingPoolMembers(accountId: fixture.account)))
        XCTAssertEqual(member.redeemable(inEra: 6), 100)
        XCTAssertEqual(member.unbonding(inEra: 6), 150)
        XCTAssertEqual(member.unbondings(inEra: 6).map(\.era), [8, 7])
        XCTAssertEqual(member.redeemable(inEra: UInt32.max), 250)
        XCTAssertEqual(member.unbonding(inEra: UInt32.max), 0)
    }

    func testMissingMemberRemainsNil() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchStakingPoolMembers(accountId: fixture.account)))
    }

    func testMemberWithoutLegacyRewardCounterDefaultsToZero() throws {
        let fixture = try PoolOperationFixture()
        var data = fixture.member()
        data.removeValue(forKey: "lastRecordedRewardCounter")
        try fixture.storage.put(.stakingPoolMembers, value: data)
        let member = try fixture.execute(fixture.factory.fetchStakingPoolMembers(accountId: fixture.account))
        XCTAssertEqual(member?.lastRecordedRewardCounter, 0)
    }

    func testMalformedMemberPointsAreNotSilentlyDiscarded() throws {
        let fixture = try PoolOperationFixture()
        var data = fixture.member()
        data["points"] = "invalid"
        try fixture.storage.put(.stakingPoolMembers, value: data)
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchStakingPoolMembers(accountId: fixture.account)))
    }

    func testMemberStorageFailurePropagates() throws {
        let fixture = try PoolOperationFixture()
        fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchStakingPoolMembers(accountId: fixture.account))) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }
}
