import SSFUtils
@testable import fearless
import XCTest

final class EraStorageMigrationTests: XCTestCase {
    private let account = Data(repeating: 1, count: 32)

    func testPagedRuntimeDoesNotDecodeLegacyCacheAsOverview() throws {
        let fixture = try configured()
        XCTAssertEqual(try fetch(fixture, paged: false).validators.first?.exposure.total, 100)
        XCTAssertEqual(try fetch(fixture, paged: true).validators.first?.exposure.total, 900)
    }

    func testLegacyRuntimeDoesNotDecodeOverviewCacheAsExposure() throws {
        let fixture = try configured()
        XCTAssertEqual(try fetch(fixture, paged: true).validators.first?.exposure.total, 900)
        XCTAssertEqual(try fetch(fixture, paged: false).validators.first?.exposure.total, 100)
    }

    func testNextEraPagedFetchDoesNotReusePreviousLegacyCache() throws {
        let fixture = try configured()
        _ = try fetch(fixture, paged: false)
        let snapshot = try fetch(fixture, paged: true, era: 8)
        XCTAssertEqual(snapshot.activeEra, 8)
        XCTAssertTrue(snapshot.validators.isEmpty)
    }

    private func configured() throws -> EraPagingFixture {
        let fixture = try EraPagingFixture()
        let factory = StorageKeyFactory()
        let eraKey = try StorageHasher.twox64Concat.hash(data: UInt32(7).scaleEncoded())
        let accountKey = try StorageHasher.twox64Concat.hash(data: account)
        let legacyKey = try factory.key(from: fearless.StorageCodingPath.erasStakers) + eraKey + accountKey
        let overviewKey = try factory
            .key(from: fearless.StorageCodingPath.erasStakersOverview) + eraKey + accountKey
        let prefsKey = try factory.key(from: fearless.StorageCodingPath.validatorPrefs) + accountKey
        try fixture.registry.engine.put(key: legacyKey, value: ["total": "100", "own": "10", "others": []])
        try fixture.registry.engine.put(key: overviewKey, value: [
            "total": "900", "own": "90", "nominatorCount": "0", "pageCount": "0"
        ])
        try fixture.registry.engine.put(key: prefsKey, value: ["commission": "0", "blocked": false])
        return fixture
    }

    private func fetch(_ fixture: EraPagingFixture, paged: Bool, era: UInt32 = 7) throws -> EraStakersInfo {
        let done = expectation(description: "storage snapshot")
        var result: EraStakersInfo?
        let completion: (EraStakersInfo) -> Void = { result = $0; done.fulfill() }
        if paged {
            fixture.service.fetchEraStakersPaged(activeEra: era, read: fixture.service.beginActiveEraRead(), completion: completion)
        } else {
            fixture.service.fetchEraStakers(activeEra: era, completion: completion)
        }
        wait(for: [done], timeout: 2)
        return try XCTUnwrap(result, fixture.logger.errors.joined(separator: "\n"))
    }
}
