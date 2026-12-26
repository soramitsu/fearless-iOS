import SSFUtils
@testable import fearless
import XCTest

final class EraPagingEmptySnapshotTests: XCTestCase {
    func testEmptyRemotePagesProduceAnEmptyEraSnapshot() throws {
        let fixture = try EraPagingFixture()
        let snapshot = try fetch(fixture, era: 7)
        XCTAssertEqual(snapshot.activeEra, 7)
        XCTAssertTrue(snapshot.validators.isEmpty)
    }

    func testPagedRuntimeDoesNotRequireRemovedLegacyStorage() throws {
        let fixture = try EraPagingFixture(includeLegacyEntry: false)
        let snapshot = try fetch(fixture, era: 7)
        XCTAssertEqual(snapshot.activeEra, 7)
        XCTAssertTrue(snapshot.validators.isEmpty)
    }

    func testEraZeroUsesExactOverviewAndPagePrefixes() throws {
        try assertPrefixes(era: 0)
    }

    func testEraMaximumUsesUnsignedFourByteEncoding() throws {
        try assertPrefixes(era: UInt32.max)
    }

    func testOrdinaryEraUsesExactOverviewAndPagePrefixes() throws {
        try assertPrefixes(era: 42)
    }

    func testFetchingANewerEraDoesNotReusePreviousEmptySnapshot() throws {
        let fixture = try EraPagingFixture()
        XCTAssertEqual(try fetch(fixture, era: 7).activeEra, 7)
        XCTAssertEqual(try fetch(fixture, era: 8).activeEra, 8)
        XCTAssertEqual(fixture.registry.engine.keys.count, 6)
    }

    private func fetch(_ fixture: EraPagingFixture, era: UInt32) throws -> EraStakersInfo {
        let done = expectation(description: "era snapshot delivered")
        var result: EraStakersInfo?
        fixture.service.fetchEraStakersPaged(activeEra: era, read: fixture.service.beginActiveEraRead()) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 2)
        return try XCTUnwrap(result, fixture.logger.errors.joined(separator: "\n"))
    }

    private func assertPrefixes(era: UInt32) throws {
        let fixture = try EraPagingFixture()
        _ = try fetch(fixture, era: era)
        let eraKey = try StorageHasher.twox64Concat.hash(data: era.scaleEncoded())
        let factory = StorageKeyFactory()
        let expected = try [
            factory.key(from: fearless.StorageCodingPath.validatorPrefs),
            factory.key(from: fearless.StorageCodingPath.erasStakersOverview) + eraKey,
            factory.key(from: fearless.StorageCodingPath.erasStakersPaged) + eraKey
        ].map { $0.toHex(includePrefix: true) }
        XCTAssertEqual(Set(fixture.registry.engine.keys), Set(expected))
        XCTAssertEqual(fixture.registry.engine.keys.count, 3)
    }
}
