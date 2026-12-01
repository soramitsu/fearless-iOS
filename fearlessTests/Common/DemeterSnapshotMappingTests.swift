@testable import fearless
import XCTest

final class DemeterSnapshotMappingTests: XCTestCase {
    override func tearDown() { ExactAssetPriceCache.shared.clear(); super.tearDown() }

    func testPoolMapsExactKeyIdentityAndAllNumericFields() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put("Pools", key: fixture.poolKey, value: [fixture.pool()])
        let snapshot = try await fixture.service().snapshot()
        let pool = try XCTUnwrap(snapshot.pools.first)
        XCTAssertEqual(snapshot.pools.count, 1)
        XCTAssertEqual(pool.identity.poolAssetId, DemeterDisplayFixture.poolId)
        XCTAssertEqual(pool.identity.rewardAssetId, DemeterDisplayFixture.rewardId)
        XCTAssertEqual(pool.identity.baseAssetId, DemeterDisplayFixture.baseId)
        XCTAssertTrue(pool.identity.isFarm)
        XCTAssertTrue(pool.isCore)
        XCTAssertFalse(pool.isRemoved)
        XCTAssertEqual(pool.multiplier, "2")
        XCTAssertEqual(pool.depositFee, "123")
        XCTAssertEqual(pool.totalTokensInPool, "123456789012345678901234567890")
        XCTAssertEqual(pool.rewards, "9")
        XCTAssertEqual(pool.rewardsToBeDistributed, "8")
    }

    func testMultiplePoolValuesKeepTheirSeparateFarmAndRemovedFlags() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put(
            "Pools",
            key: fixture.poolKey,
            value: [fixture.pool(), fixture.pool(farm: false, removed: true)]
        )
        let pools = try await fixture.service().snapshot().pools
        XCTAssertEqual(pools.count, 2)
        XCTAssertTrue(pools[0].identity.isFarm)
        XCTAssertFalse(pools[1].identity.isFarm)
        XCTAssertTrue(pools[1].isRemoved)
    }

    func testDistinctPoolStorageKeysProduceDistinctAssetIdentities() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put("Pools", key: fixture.poolKey, value: [fixture.pool()])
        let other = Data(repeating: 0x33, count: 32) + Data(repeating: 0x22, count: 32)
        try await fixture.storage.put("Pools", key: other, value: [fixture.pool()])
        let pools = try await fixture.service().snapshot().pools
        XCTAssertEqual(
            pools.map(\.identity.poolAssetId),
            [DemeterDisplayFixture.poolId, "0x" + String(repeating: "33", count: 32)]
        )
    }

    func testShortPoolKeyIsIgnored() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put("Pools", key: Data(repeating: 1, count: 63), value: [fixture.pool()])
        let pools = try await fixture.service().snapshot().pools
        XCTAssertTrue(pools.isEmpty)
    }

    func testMissingPoolValueIsIgnored() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put("Pools", key: fixture.poolKey, value: nil)
        let pools = try await fixture.service().snapshot().pools
        XCTAssertTrue(pools.isEmpty)
    }

    func testEmptyPoolVectorProducesNoRows() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put("Pools", key: fixture.poolKey, value: [])
        let pools = try await fixture.service().snapshot().pools
        XCTAssertTrue(pools.isEmpty)
    }

    func testRewardTokenMapsKeyAndIndependentAllocationFields() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put("TokenInfos", key: fixture.rewardKey, value: fixture.reward())
        let snapshot = try await fixture.service().snapshot()
        let token = try XCTUnwrap(snapshot.rewardTokens[DemeterDisplayFixture.rewardId])
        XCTAssertEqual(snapshot.rewardTokens.count, 1)
        XCTAssertEqual(token.assetId, DemeterDisplayFixture.rewardId)
        XCTAssertEqual(token.farmsTotalMultiplier, "1")
        XCTAssertEqual(token.stakingTotalMultiplier, "2")
        XCTAssertEqual(token.tokenPerBlock, "3")
        XCTAssertEqual(token.farmsAllocation, "4")
        XCTAssertEqual(token.stakingAllocation, "5")
    }

    func testShortRewardKeyIsIgnored() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put(
            "TokenInfos",
            key: Data(repeating: 1, count: 31),
            value: fixture.reward()
        )
        let tokens = try await fixture.service().snapshot().rewardTokens
        XCTAssertTrue(tokens.isEmpty)
    }

    func testMissingRewardValueIsIgnored() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put("TokenInfos", key: fixture.rewardKey, value: nil)
        let tokens = try await fixture.service().snapshot().rewardTokens
        XCTAssertTrue(tokens.isEmpty)
    }

    func testPositionPreservesIdentityAndLargeIntegerAmounts() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put("UserInfos", key: Data(), value: [fixture.position()])
        let snapshot = try await fixture.service().snapshot()
        let position = try XCTUnwrap(snapshot.positions.first)
        XCTAssertEqual(snapshot.positions.count, 1)
        XCTAssertEqual(position.identity.baseAssetId, DemeterDisplayFixture.baseId)
        XCTAssertEqual(position.identity.poolAssetId, DemeterDisplayFixture.poolId)
        XCTAssertEqual(position.identity.rewardAssetId, DemeterDisplayFixture.rewardId)
        XCTAssertTrue(position.identity.isFarm)
        XCTAssertEqual(position.pooledTokens, "123456789012345678901234567890")
        XCTAssertEqual(position.rewards, "42")
    }

    func testMultiplePositionValuesKeepTheirPoolKind() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put(
            "UserInfos",
            key: Data(),
            value: [fixture.position(), fixture.position(farm: false)]
        )
        let positions = try await fixture.service().snapshot().positions
        XCTAssertEqual(positions.map(\.identity.isFarm), [true, false])
    }

    func testMissingPositionValueIsIgnored() async throws {
        let fixture = try DemeterSnapshotFixture()
        try await fixture.storage.put("UserInfos", key: Data(), value: nil)
        let positions = try await fixture.service().snapshot().positions
        XCTAssertTrue(positions.isEmpty)
    }

    func testMalformedPoolValueFailsInsteadOfInventingBalances() async throws {
        let fixture = try DemeterSnapshotFixture()
        var value = fixture.pool()
        value["totalTokensInPool"] = "invalid"
        try await fixture.storage.put("Pools", key: fixture.poolKey, value: [value])
        do {
            _ = try await fixture.service().snapshot()
            XCTFail("Malformed runtime integer must fail decoding")
        } catch { XCTAssertTrue(error is DecodingError) }
    }

    func testMalformedRewardValueFailsInsteadOfInventingEmissions() async throws {
        let fixture = try DemeterSnapshotFixture()
        var value = fixture.reward()
        value["tokenPerBlock"] = "invalid"
        try await fixture.storage.put("TokenInfos", key: fixture.rewardKey, value: value)
        do {
            _ = try await fixture.service().snapshot()
            XCTFail("Malformed runtime integer must fail decoding")
        } catch { XCTAssertTrue(error is DecodingError) }
    }
}
