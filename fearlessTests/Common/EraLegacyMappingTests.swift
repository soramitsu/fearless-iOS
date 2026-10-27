import BigInt
import SSFUtils
@testable import fearless
import XCTest

final class EraLegacyMappingTests: XCTestCase {
    private let validator = Data(repeating: 1, count: 32)
    private let nominator = Data(repeating: 2, count: 32)

    func testEmptyRemoteStorageProducesEmptySnapshot() throws {
        let fixture = try EraPagingFixture()
        XCTAssertTrue(try fetch(fixture).validators.isEmpty)
    }

    func testEraZeroUsesExactUnsignedPrefix() throws { try assertPrefix(era: 0) }
    func testEraMaximumUsesExactUnsignedPrefix() throws { try assertPrefix(era: UInt32.max) }

    func testRemoteExposurePreservesAccountAndAmounts() throws {
        let fixture = try populated()
        let value = try XCTUnwrap(fetch(fixture).validators.first)
        XCTAssertEqual(value.accountId, validator)
        XCTAssertEqual(value.exposure.total, 1000)
        XCTAssertEqual(value.exposure.own, 100)
    }

    func testPreferencesPreserveCommissionAndBlockingState() throws {
        let fixture = try populated()
        try addPrefs(fixture, commission: "150000000", blocked: true)
        let value = try XCTUnwrap(fetch(fixture).validators.first)
        XCTAssertEqual(value.prefs.commission, 150_000_000)
        XCTAssertTrue(value.prefs.blocked)
    }

    func testMissingPreferencesDoNotInventAValidator() throws {
        let fixture = try populated(includePrefs: false)
        XCTAssertTrue(try fetch(fixture).validators.isEmpty)
    }

    func testNominatorsAreSortedByStakeDescending() throws {
        let fixture = try populated()
        let other = Data(repeating: 3, count: 32)
        try addExposure(fixture, others: [individual(nominator, "10"), individual(other, "30")])
        let value = try XCTUnwrap(fetch(fixture).validators.first)
        XCTAssertEqual(value.exposure.others.map(\.who), [other, nominator])
        XCTAssertEqual(value.exposure.others.map(\.value), [30, 10])
    }

    func testLargeStakeKeepsAllIntegerDigits() throws {
        let fixture = try populated()
        let amount = "123456789012345678901234567890"
        try addExposure(fixture, others: [individual(nominator, amount)])
        let value = try XCTUnwrap(fetch(fixture).validators.first?.exposure.others.first)
        XCTAssertEqual(value.value, BigUInt(amount))
    }

    func testCachedExposureStillRefreshesPreferences() throws {
        let fixture = try populated()
        _ = try fetch(fixture)
        let firstCount = fixture.registry.engine.keys.count
        try addPrefs(fixture, commission: "250000000", blocked: true)
        let value = try XCTUnwrap(fetch(fixture).validators.first)
        XCTAssertEqual(value.prefs.commission, 250_000_000)
        XCTAssertTrue(value.prefs.blocked)
        XCTAssertEqual(fixture.registry.engine.keys.count, firstCount)
    }

    func testCachedExposureKeepsNominatorOrdering() throws {
        let fixture = try populated()
        try addExposure(fixture, others: [individual(nominator, "10"), individual(validator, "20")])
        _ = try fetch(fixture)
        let value = try XCTUnwrap(fetch(fixture).validators.first)
        XCTAssertEqual(value.exposure.others.map(\.value), [20, 10])
    }

    func testNextEraDoesNotReuseOldExposure() throws {
        let fixture = try populated()
        XCTAssertEqual(try fetch(fixture).validators.count, 1)
        let next = try fetch(fixture, era: 8)
        XCTAssertEqual(next.activeEra, 8)
        XCTAssertTrue(next.validators.isEmpty)
    }

    private func assertPrefix(era: UInt32) throws {
        let fixture = try EraPagingFixture()
        _ = try fetch(fixture, era: era)
        let expected = try exposurePrefix(era: era).toHex(includePrefix: true)
        XCTAssertEqual(fixture.registry.engine.keys, [expected])
    }

    private func populated(includePrefs: Bool = true) throws -> EraPagingFixture {
        let fixture = try EraPagingFixture()
        try addExposure(fixture)
        if includePrefs { try addPrefs(fixture) }
        return fixture
    }

    private func addExposure(_ fixture: EraPagingFixture, others: [[String: String]] = []) throws {
        let key = try exposurePrefix(era: 7) + StorageHasher.twox64Concat.hash(data: validator)
        try fixture.registry.engine.put(key: key, value: ["total": "1000", "own": "100", "others": others])
    }

    private func addPrefs(
        _ fixture: EraPagingFixture, commission: String = "123456789", blocked: Bool = false
    ) throws {
        let key = try StorageKeyFactory().key(from: fearless.StorageCodingPath.validatorPrefs) +
            StorageHasher.twox64Concat.hash(data: validator)
        try fixture.registry.engine.put(key: key, value: ["commission": commission, "blocked": blocked])
    }

    private func individual(_ account: Data, _ amount: String) -> [String: String] {
        ["who": account.toHex(includePrefix: true), "value": amount]
    }

    private func exposurePrefix(era: UInt32) throws -> Data {
        try StorageKeyFactory().key(from: fearless.StorageCodingPath.erasStakers) +
            StorageHasher.twox64Concat.hash(data: era.scaleEncoded())
    }

    private func fetch(_ fixture: EraPagingFixture, era: UInt32 = 7) throws -> EraStakersInfo {
        let done = expectation(description: "legacy era snapshot")
        var result: EraStakersInfo?
        fixture.service.fetchEraStakers(activeEra: era) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 2)
        return try XCTUnwrap(result, fixture.logger.errors.joined(separator: "\n"))
    }
}
