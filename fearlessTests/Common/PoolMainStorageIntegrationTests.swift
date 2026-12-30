import BigInt
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class PoolMainStorageIntegrationTests: XCTestCase {
    func testNetworkSnapshotUsesRealOperationGraphAndDistinctStorageKeys() throws {
        let fixture = try PoolMainFixture(start: false, useStorage: true)
        try fixture.storage.put(.stakingPoolMinJoinBond, value: "201")
        try fixture.storage.put(.stakingPoolMinCreateBond, value: "502")
        try fixture.storage.put(.stakingPoolMaxPools, value: "33")
        try fixture.storage.put(.stakingPoolMaxPoolMembers, value: "74")
        try fixture.storage.put(.stakingPoolMaxPoolMembersPerPool, value: "15")
        try fixture.storage.put(.stakingPoolCounterForBondedPools, value: "6")
        fixture.interactor.setup(with: fixture.output); fixture.execute()
        let info = try XCTUnwrap(fixture.output.networks.last)
        XCTAssertEqual(info.minJoinBond, 201); XCTAssertEqual(info.minCreateBond, 502)
        XCTAssertEqual(info.possiblePoolsCount, 33); XCTAssertEqual(info.maxPoolsMembers, 74)
        XCTAssertEqual(info.maxMembersInPool, 15); XCTAssertEqual(info.existingPoolsCount, 6)
    }

    func testMalformedLimitPreservesOtherDecodedStorageFields() throws {
        let fixture = try PoolMainFixture(start: false, useStorage: true)
        try fixture.storage.put(.stakingPoolMinJoinBond, value: "invalid")
        try fixture.storage.put(.stakingPoolMinCreateBond, value: "502")
        fixture.interactor.setup(with: fixture.output); fixture.execute()
        let info = try XCTUnwrap(fixture.output.networks.last)
        XCTAssertNil(info.minJoinBond); XCTAssertEqual(info.minCreateBond, 502)
    }

    func testMemberStorageKeepsLargePointsAndRequestedAccount() throws {
        let fixture = try PoolMainFixture(start: false, useStorage: true)
        try fixture.storage.put(.stakingPoolMembers, value: [
            "poolId": "17", "points": "123456789012345678901234567890",
            "lastRecordedRewardCounter": "19", "unbondingEras": []
        ] as [String: Any])
        fixture.interactor.setup(with: fixture.output); fixture.execute()
        let member = try XCTUnwrap(fixture.output.members.last ?? nil)
        XCTAssertEqual(member.points.description, "123456789012345678901234567890")
        XCTAssertEqual(member.poolId.value, 17)
        XCTAssertEqual(fixture.storage.accountParameters, [fixture.account])
    }

    func testMissingMemberIsDeliveredAsAbsent() throws {
        let fixture = try PoolMainFixture(start: false, useStorage: true)
        fixture.interactor.setup(with: fixture.output); fixture.execute()
        XCTAssertGreaterThan(fixture.output.members.count, 1)
        XCTAssertTrue(fixture.output.members.allSatisfy { $0 == nil })
    }

    func testPendingRewardDecodesUnsigned128WithoutNarrowing() throws {
        let fixture = try PoolMainFixture(start: false, useStorage: true)
        fixture.registry.engine.response = "0x" + String(repeating: "ff", count: 16)
        fixture.interactor.setup(with: fixture.output); fixture.execute()
        XCTAssertEqual(fixture.output.pending.last ?? nil, (BigUInt(1) << 128) - 1)
        XCTAssertEqual(fixture.registry.engine.parameters?.last, fixture.account.toHex(includePrefix: true))
    }

    func testMalformedPendingPayloadIsReportedThroughPresenterErrorChannel() throws {
        let fixture = try PoolMainFixture(start: false, useStorage: true)
        fixture.registry.engine.response = "invalid"
        fixture.interactor.setup(with: fixture.output); fixture.execute()
        XCTAssertEqual(fixture.output.pendingErrors.count, 1)
        XCTAssertTrue(fixture.output.pending.isEmpty)
    }
}
