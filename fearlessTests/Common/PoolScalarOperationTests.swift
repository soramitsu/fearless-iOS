@testable import fearless
import BigInt
import SSFUtils
import XCTest

final class PoolScalarOperationTests: XCTestCase {
    func testMaximumPoolsUsesItsStorageKeyAndPreservesUInt32Maximum() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.stakingPoolMaxPools, value: String(UInt32.max))
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMaxStakingPoolsCount()), UInt32.max)
        XCTAssertEqual(
            fixture.storage.requestedPaths.map(\.itemName), [fearless.StorageCodingPath.stakingPoolMaxPools.itemName]
        )
        XCTAssertEqual(
            fixture.storage.queriedKeys[fearless.StorageCodingPath.stakingPoolMaxPools.itemName],
            [try StorageKeyFactory().key(from: .stakingPoolMaxPools)]
        )
    }

    func testMaximumPoolsDistinguishesMissingValueAndZero() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchMaxStakingPoolsCount()))
        try fixture.storage.put(.stakingPoolMaxPools, value: "0")
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMaxStakingPoolsCount()), 0)
    }

    func testMaximumPoolsPropagatesStorageFailure() throws {
        let fixture = try PoolOperationFixture()
        fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchMaxStakingPoolsCount())) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }

    func testMaximumMembersUsesItsStorageKeyAndPreservesUInt32Maximum() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.stakingPoolMaxPoolMembers, value: String(UInt32.max))
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMaxPoolMembers()), UInt32.max)
        XCTAssertEqual(
            fixture.storage.requestedPaths.map(\.itemName),
            [fearless.StorageCodingPath.stakingPoolMaxPoolMembers.itemName]
        )
        XCTAssertEqual(
            fixture.storage.queriedKeys[fearless.StorageCodingPath.stakingPoolMaxPoolMembers.itemName],
            [try StorageKeyFactory().key(from: .stakingPoolMaxPoolMembers)]
        )
    }

    func testMaximumMembersDistinguishesMissingValueAndZero() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchMaxPoolMembers()))
        try fixture.storage.put(.stakingPoolMaxPoolMembers, value: "0")
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMaxPoolMembers()), 0)
    }

    func testMaximumMembersPropagatesStorageFailure() throws {
        let fixture = try PoolOperationFixture()
        fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchMaxPoolMembers())) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }

    func testBondedCounterUsesItsStorageKeyAndPreservesUInt32Maximum() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.stakingPoolCounterForBondedPools, value: String(UInt32.max))
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchCounterForBondedPools()), UInt32.max)
        XCTAssertEqual(
            fixture.storage.requestedPaths.map(\.itemName),
            [fearless.StorageCodingPath.stakingPoolCounterForBondedPools.itemName]
        )
        XCTAssertEqual(
            fixture.storage.queriedKeys[fearless.StorageCodingPath.stakingPoolCounterForBondedPools.itemName],
            [try StorageKeyFactory().key(from: .stakingPoolCounterForBondedPools)]
        )
    }

    func testBondedCounterDistinguishesMissingValueAndZero() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchCounterForBondedPools()))
        try fixture.storage.put(.stakingPoolCounterForBondedPools, value: "0")
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchCounterForBondedPools()), 0)
    }

    func testBondedCounterPropagatesStorageFailure() throws {
        let fixture = try PoolOperationFixture()
        fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchCounterForBondedPools())) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }

    func testMembersPerPoolUsesItsStorageKeyAndPreservesUInt32Maximum() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.stakingPoolMaxPoolMembersPerPool, value: String(UInt32.max))
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMaxPoolMembersPerPool()), UInt32.max)
        XCTAssertEqual(
            fixture.storage.requestedPaths.map(\.itemName),
            [fearless.StorageCodingPath.stakingPoolMaxPoolMembersPerPool.itemName]
        )
        XCTAssertEqual(
            fixture.storage.queriedKeys[fearless.StorageCodingPath.stakingPoolMaxPoolMembersPerPool.itemName],
            [try StorageKeyFactory().key(from: .stakingPoolMaxPoolMembersPerPool)]
        )
    }

    func testMembersPerPoolDistinguishesMissingValueAndZero() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchMaxPoolMembersPerPool()))
        try fixture.storage.put(.stakingPoolMaxPoolMembersPerPool, value: "0")
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMaxPoolMembersPerPool()), 0)
    }

    func testMembersPerPoolPropagatesStorageFailure() throws {
        let fixture = try PoolOperationFixture()
        fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchMaxPoolMembersPerPool())) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }

    func testLastPoolIdUsesItsStorageKeyAndPreservesUInt32Maximum() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.stakingPoolLastPoolId, value: String(UInt32.max))
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchLastPoolId()), UInt32.max)
        XCTAssertEqual(
            fixture.storage.requestedPaths.map(\.itemName), [fearless.StorageCodingPath.stakingPoolLastPoolId.itemName]
        )
        XCTAssertEqual(
            fixture.storage.queriedKeys[fearless.StorageCodingPath.stakingPoolLastPoolId.itemName],
            [try StorageKeyFactory().key(from: .stakingPoolLastPoolId)]
        )
    }

    func testLastPoolIdDistinguishesMissingValueAndZero() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchLastPoolId()))
        try fixture.storage.put(.stakingPoolLastPoolId, value: "0")
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchLastPoolId()), 0)
    }

    func testLastPoolIdPropagatesStorageFailure() throws {
        let fixture = try PoolOperationFixture()
        fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchLastPoolId())) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }

    func testJoinBondPreservesValueAboveUInt64() throws {
        let fixture = try PoolOperationFixture()
        let amount = "340282366920938463463374607431768211455"
        try fixture.storage.put(.stakingPoolMinJoinBond, value: amount)
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMinJoinBondOperation()), BigUInt(amount))
        XCTAssertEqual(
            fixture.storage.requestedPaths.map(\.itemName), [fearless.StorageCodingPath.stakingPoolMinJoinBond.itemName]
        )
    }

    func testJoinBondMissingValueDoesNotBecomeZero() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchMinJoinBondOperation()))
        try fixture.storage.put(.stakingPoolMinJoinBond, value: "0")
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMinJoinBondOperation()), BigUInt.zero)
    }

    func testCreateBondPreservesValueAboveUInt64() throws {
        let fixture = try PoolOperationFixture()
        let amount = "340282366920938463463374607431768211455"
        try fixture.storage.put(.stakingPoolMinCreateBond, value: amount)
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMinCreateBondOperation()), BigUInt(amount))
        XCTAssertEqual(
            fixture.storage.requestedPaths.map(\.itemName),
            [fearless.StorageCodingPath.stakingPoolMinCreateBond.itemName]
        )
    }

    func testCreateBondMissingValueDoesNotBecomeZero() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchMinCreateBondOperation()))
        try fixture.storage.put(.stakingPoolMinCreateBond, value: "0")
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchMinCreateBondOperation()), BigUInt.zero)
    }
}
