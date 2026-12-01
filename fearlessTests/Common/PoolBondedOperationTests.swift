@testable import fearless
import BigInt
import XCTest

final class PoolBondedOperationTests: XCTestCase {
    func testPoolListJoinsReorderedMetadataByPoolId() throws {
        let fixture = try PoolOperationFixture()
        try fixture.pool(17)
        try fixture.pool(29, points: "900", state: "Blocked")
        try fixture.metadata(29, data: Data("Second".utf8))
        try fixture.metadata(17, data: Data("First".utf8))
        let pools = try fixture.execute(fixture.factory.fetchBondedPoolsOperation())
        XCTAssertEqual(Set(pools.map(\.id)), Set(["17", "29"]))
        XCTAssertEqual(pools.first { $0.id == "17" }?.name, "First")
        XCTAssertEqual(pools.first { $0.id == "29" }?.name, "Second")
        XCTAssertEqual(pools.first { $0.id == "29" }?.info.points, BigUInt(900))
        XCTAssertEqual(pools.first { $0.id == "29" }?.info.state, .blocked)
        XCTAssertEqual(fixture.storage.stringParameters["Metadata"], ["17", "29"])
    }

    func testPoolWithoutMetadataRemainsSelectable() throws {
        let fixture = try PoolOperationFixture()
        try fixture.pool(17)
        let pools = try fixture.execute(fixture.factory.fetchBondedPoolsOperation())
        XCTAssertEqual(pools.map(\.id), ["17"])
        XCTAssertEqual(pools.first?.name, "")
    }

    func testExplicitNilMetadataValueKeepsTheBondedPool() throws {
        let fixture = try PoolOperationFixture()
        try fixture.pool(17)
        try fixture.metadata(17, data: nil)
        let pools = try fixture.execute(fixture.factory.fetchBondedPoolsOperation())
        XCTAssertEqual(pools.map(\.id), ["17"])
        XCTAssertEqual(pools.first?.name, "")
    }

    func testPartialMetadataDoesNotDiscardOtherBondedPools() throws {
        let fixture = try PoolOperationFixture()
        try fixture.pool(17, name: "First")
        try fixture.pool(29)
        let pools = try fixture.execute(fixture.factory.fetchBondedPoolsOperation())
        XCTAssertEqual(pools.map(\.id), ["17", "29"])
        XCTAssertEqual(pools.map(\.name), ["First", ""])
    }

    func testUnrelatedMetadataDoesNotCreateAPool() throws {
        let fixture = try PoolOperationFixture()
        try fixture.pool(17, name: "First")
        try fixture.metadata(99, data: Data("Unknown".utf8))
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchBondedPoolsOperation()).map(\.id), ["17"])
    }

    func testNullPoolStorageIsSkipped() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.bondedPools, key: fixture.key(5), value: nil)
        try fixture.pool(17, name: "Live")
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchBondedPoolsOperation()).map(\.id), ["17"])
    }

    func testEmptyPoolListIsEmpty() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertTrue(try fixture.execute(fixture.factory.fetchBondedPoolsOperation()).isEmpty)
        XCTAssertEqual(fixture.storage.stringParameters["Metadata"], [])
    }

    func testOnePoolPreservesRolesAndAmountsWithoutUnitConversion() throws {
        let fixture = try PoolOperationFixture()
        try fixture.pool(17, name: "Pool", points: "999999999999999999999", state: "Destroying")
        let pool = try XCTUnwrap(fixture.execute(fixture.factory.fetchBondedPoolOperation(poolId: "17")))
        XCTAssertEqual(pool.id, "17")
        XCTAssertEqual(pool.name, "Pool")
        XCTAssertEqual(pool.info.points, BigUInt("999999999999999999999"))
        XCTAssertEqual(pool.info.state, .destroying)
        XCTAssertEqual(pool.info.memberCounter, 3)
        XCTAssertEqual(pool.info.roles.depositor, fixture.account)
        XCTAssertEqual(pool.info.roles.root, fixture.account)
        XCTAssertNil(pool.info.roles.nominator)
        XCTAssertEqual(fixture.storage.stringParameters["BondedPools"], ["17"])
    }

    func testMissingPoolReturnsNilWithoutRequestingInvalidMetadataId() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchBondedPoolOperation(poolId: "17")))
        XCTAssertFalse(fixture.storage.stringParameters["Metadata", default: []].contains(""))
    }

    func testOnePoolWithoutMetadataKeepsAnEmptyName() throws {
        let fixture = try PoolOperationFixture()
        try fixture.pool(17)
        let pool = try XCTUnwrap(fixture.execute(fixture.factory.fetchBondedPoolOperation(poolId: "17")))
        XCTAssertEqual(pool.id, "17")
        XCTAssertEqual(pool.name, "")
    }

    func testOnePoolWithInvalidUTF8MetadataKeepsAnEmptyName() throws {
        let fixture = try PoolOperationFixture()
        try fixture.pool(17)
        try fixture.metadata(17, data: Data([0xFF]))
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchBondedPoolOperation(poolId: "17"))?.name, "")
    }

    func testPoolMetadataFailureRemainsAnError() throws {
        let fixture = try PoolOperationFixture()
        try fixture.pool(17)
        fixture.storage.failures["Metadata"] = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchBondedPoolsOperation())) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }

    func testMalformedPoolKeyFailsInsteadOfSelectingAnotherPool() throws {
        let fixture = try PoolOperationFixture()
        try fixture.storage.put(.bondedPools, key: Data([1]), value: fixture.info())
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchBondedPoolsOperation()))
    }
}
