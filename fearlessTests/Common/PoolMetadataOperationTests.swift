@testable import fearless
import XCTest

final class PoolMetadataOperationTests: XCTestCase {
    func testMetadataPreservesUnicodeAndSelectedPoolId() throws {
        let fixture = try PoolOperationFixture()
        try fixture.metadata(17, data: Data("池 🌊".utf8))
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchPoolMetadataOperation(poolId: "17")), "池 🌊")
        XCTAssertEqual(fixture.storage.stringParameters["Metadata"], ["17"])
    }

    func testMissingMetadataIsNil() throws {
        let fixture = try PoolOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.fetchPoolMetadataOperation(poolId: "17")))
    }

    func testExplicitMissingMetadataIsNil() throws {
        let fixture = try PoolOperationFixture()
        try fixture.metadata(17, data: nil)
        XCTAssertNil(try fixture.execute(fixture.factory.fetchPoolMetadataOperation(poolId: "17")))
    }

    func testEmptyMetadataRemainsEmptyString() throws {
        let fixture = try PoolOperationFixture()
        try fixture.metadata(17, data: Data())
        XCTAssertEqual(try fixture.execute(fixture.factory.fetchPoolMetadataOperation(poolId: "17")), "")
    }

    func testInvalidUTF8MetadataIsNil() throws {
        let fixture = try PoolOperationFixture()
        try fixture.metadata(17, data: Data([0xFF, 0xFE]))
        XCTAssertNil(try fixture.execute(fixture.factory.fetchPoolMetadataOperation(poolId: "17")))
    }

    func testMetadataStorageErrorPropagates() throws {
        let fixture = try PoolOperationFixture()
        fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchPoolMetadataOperation(poolId: "17"))) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
    }

    func testMetadataRuntimeFailurePreventsStorageRequest() throws {
        let fixture = try PoolOperationFixture()
        fixture.registry.runtime.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.fetchPoolMetadataOperation(poolId: "17"))) {
            XCTAssertEqual($0 as NSError, fixture.error)
        }
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }
}
