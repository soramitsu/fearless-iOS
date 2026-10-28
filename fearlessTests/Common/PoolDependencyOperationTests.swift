@testable import fearless
import XCTest

final class PoolDependencyOperationTests: XCTestCase {
    func testEveryStorageOperationRejectsUnavailableRuntime() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.hasRuntime = false
        for request in storageRequests(fixture) {
            XCTAssertThrowsError(try request())
        }
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account)))
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testEveryStorageOperationRejectsUnavailableConnection() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.hasConnection = false
        for request in storageRequests(fixture) {
            XCTAssertThrowsError(try request())
        }
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchPendingRewards(accountId: fixture.account)))
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testEveryStorageOperationPropagatesRuntimeConstructionFailure() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.runtime.failure = fixture.error
        for request in storageRequests(fixture) {
            XCTAssertThrowsError(try request()) { XCTAssertEqual($0 as NSError, fixture.error) }
        }
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testEveryStorageOperationPropagatesStorageFailure() throws {
        let fixture = try PoolOperationFixture()
        fixture.storage.failure = fixture.error
        for request in storageRequests(fixture) {
            XCTAssertThrowsError(try request()) { XCTAssertEqual($0 as NSError, fixture.error) }
        }
    }

    private func storageRequests(_ fixture: PoolOperationFixture) -> [() throws -> Void] {
        [
            { _ = try fixture.execute(fixture.factory.fetchBondedPoolsOperation()) },
            { _ = try fixture.execute(fixture.factory.fetchBondedPoolOperation(poolId: "17")) },
            { _ = try fixture.execute(fixture.factory.fetchPoolMetadataOperation(poolId: "17")) },
            { _ = try fixture.execute(fixture.factory.fetchMinJoinBondOperation()) },
            { _ = try fixture.execute(fixture.factory.fetchMinCreateBondOperation()) },
            { _ = try fixture.execute(fixture.factory.fetchStakingPoolMembers(accountId: fixture.account)) },
            { _ = try fixture.execute(fixture.factory.fetchMaxStakingPoolsCount()) },
            { _ = try fixture.execute(fixture.factory.fetchMaxPoolMembers()) },
            { _ = try fixture.execute(fixture.factory.fetchCounterForBondedPools()) },
            { _ = try fixture.execute(fixture.factory.fetchMaxPoolMembersPerPool()) },
            { _ = try fixture.execute(fixture.factory.fetchPoolRewardsOperation(poolId: "17")) },
            { _ = try fixture.execute(fixture.factory.fetchLastPoolId()) }
        ]
    }
}
