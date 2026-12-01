@testable import fearless
import SSFUtils
import XCTest

final class DemeterSnapshotDiscoveryTests: XCTestCase {
    override func tearDown() { ExactAssetPriceCache.shared.clear(); super.tearDown() }

    func testMissingRuntimeCannotConstructService() throws {
        let fixture = try DemeterSnapshotFixture()
        fixture.registry.hasRuntime = false
        XCTAssertNil(DemeterRuntimeService(
            wallet: fixture.display.wallet,
            chain: fixture.display.chain,
            chainRegistry: fixture.registry,
            storageFactory: fixture.storage
        ))
    }

    func testMissingConnectionCannotConstructService() throws {
        let fixture = try DemeterSnapshotFixture()
        fixture.registry.hasConnection = false
        XCTAssertNil(DemeterRuntimeService(
            wallet: fixture.display.wallet,
            chain: fixture.display.chain,
            chainRegistry: fixture.registry,
            storageFactory: fixture.storage
        ))
    }

    func testAbsentPalletReturnsUnavailableWithoutStorageQueries() async throws {
        let fixture = try DemeterSnapshotFixture(module: "OtherPallet")
        let snapshot = try await fixture.service().snapshot()
        XCTAssertFalse(snapshot.capabilities.palletAvailable)
        XCTAssertTrue(snapshot.pools.isEmpty)
        XCTAssertTrue(snapshot.rewardTokens.isEmpty)
        XCTAssertTrue(snapshot.positions.isEmpty)
        let requests = await fixture.storage.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testMissingPoolStorageReturnsUnavailableWithoutQueries() async throws {
        let fixture = try DemeterSnapshotFixture(paths: ["TokenInfos", "UserInfos"])
        let snapshot = try await fixture.service().snapshot()
        XCTAssertTrue(snapshot.capabilities.palletAvailable)
        XCTAssertFalse(snapshot.capabilities.canBrowse)
        let requests = await fixture.storage.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testMissingTokenStorageReturnsUnavailableWithoutQueries() async throws {
        let fixture = try DemeterSnapshotFixture(paths: ["Pools", "UserInfos"])
        let snapshot = try await fixture.service().snapshot()
        XCTAssertFalse(snapshot.capabilities.canBrowse)
        let requests = await fixture.storage.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testMissingUserStorageKeepsPublicPoolDiscovery() async throws {
        let fixture = try DemeterSnapshotFixture(paths: ["Pools", "TokenInfos"])
        let snapshot = try await fixture.service().snapshot()
        XCTAssertTrue(snapshot.capabilities.canBrowse)
        XCTAssertTrue(snapshot.positions.isEmpty)
        let requests = await fixture.storage.requests
        XCTAssertEqual(Set(requests), ["Pools", "TokenInfos"])
    }

    func testNoCallsProducesReadOnlyCapabilities() async throws {
        let fixture = try DemeterSnapshotFixture(calls: [])
        let snapshot = try await fixture.service().snapshot()
        XCTAssertTrue(snapshot.capabilities.canBrowse)
        XCTAssertFalse(snapshot.capabilities.canMutate)
    }

    func testRuntimeCallNamesArePreserved() async throws {
        let fixture = try DemeterSnapshotFixture(calls: ["deposit", "withdraw", "get_rewards", "set_fee"])
        let snapshot = try await fixture.service().snapshot()
        XCTAssertTrue(snapshot.capabilities.canMutate)
        XCTAssertEqual(snapshot.capabilities.calls, ["deposit", "withdraw", "get_rewards", "set_fee"])
        XCTAssertEqual(snapshot.capabilities.resolvedCallName("getRewards"), "get_rewards")
    }

    func testPalletCaseUsesActualMetadataNameForPrefixKeys() async throws {
        let name = "demeterfarmingplatform"
        let fixture = try DemeterSnapshotFixture(module: name)
        let snapshot = try await fixture.service().snapshot()
        XCTAssertTrue(snapshot.capabilities.canBrowse)
        let keys = await fixture.storage.keys
        XCTAssertEqual(
            keys["Pools"],
            [try StorageKeyFactory().createStorageKey(moduleName: name, storageName: "Pools")]
        )
        XCTAssertEqual(
            keys["TokenInfos"],
            [try StorageKeyFactory().createStorageKey(moduleName: name, storageName: "TokenInfos")]
        )
    }

    func testPositionLookupUsesSelectedWalletAccount() async throws {
        let fixture = try DemeterSnapshotFixture()
        _ = try await fixture.service().snapshot()
        let accounts = await fixture.storage.accounts
        XCTAssertEqual(accounts, [try XCTUnwrap(fixture.display.wallet.substrateAccountId)])
    }

    func testRuntimeFailurePropagatesWithoutStorageQueries() async throws {
        let fixture = try DemeterSnapshotFixture()
        let error = NSError(domain: "runtime unavailable", code: 7)
        fixture.runtime.failure = error
        try await fixture.assertFailure(error)
        let requests = await fixture.storage.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testPoolFailureDoesNotReturnAPartialSnapshot() async throws {
        let fixture = try DemeterSnapshotFixture()
        let error = NSError(domain: "pool unavailable", code: 8)
        await fixture.storage.fail("Pools", error: error)
        try await fixture.assertFailure(error)
    }

    func testRewardTokenFailureDoesNotReturnAPartialSnapshot() async throws {
        let fixture = try DemeterSnapshotFixture()
        let error = NSError(domain: "token unavailable", code: 9)
        await fixture.storage.fail("TokenInfos", error: error)
        try await fixture.assertFailure(error)
    }

    func testPositionFailureDoesNotReturnAPartialSnapshot() async throws {
        let fixture = try DemeterSnapshotFixture()
        let error = NSError(domain: "positions unavailable", code: 10)
        await fixture.storage.fail("UserInfos", error: error)
        try await fixture.assertFailure(error)
    }

    func testStorageCancellationRemainsCancellation() async throws {
        let fixture = try DemeterSnapshotFixture()
        await fixture.storage.fail("Pools", error: CancellationError())
        do {
            _ = try await fixture.service().snapshot()
            XCTFail("Cancellation must propagate")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}
