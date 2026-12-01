import BigInt
import SSFUtils
@testable import fearless
import XCTest

final class EraPagingMappingTests: XCTestCase {
    private let validator = Data(repeating: 1, count: 32)
    private let nominator = Data(repeating: 2, count: 32)

    func testMetadataAndPreferencesJoinByExactAccountId() throws {
        let fixture = try populated()
        let value = try XCTUnwrap(fetch(fixture).validators.first)
        XCTAssertEqual(value.accountId, validator)
        XCTAssertEqual(value.exposure.total, 1000)
        XCTAssertEqual(value.exposure.own, 100)
        XCTAssertEqual(value.prefs.commission, 123_456_789)
        XCTAssertFalse(value.prefs.blocked)
    }

    func testValidatorWithoutPreferencesIsNotInvented() throws {
        let fixture = try populated(includePrefs: false)
        XCTAssertTrue(try fetch(fixture).validators.isEmpty)
    }

    func testMissingNominatorPagesLeavesExposureAmountsIntact() throws {
        let fixture = try populated()
        let value = try XCTUnwrap(fetch(fixture).validators.first)
        XCTAssertTrue(value.exposure.others.isEmpty)
        XCTAssertEqual(value.exposure.total, 1000)
    }

    func testNominatorPagePreservesExactLargeIntegerStake() throws {
        let fixture = try populated()
        let amount = "123456789012345678901234567890"
        try addPage(fixture, page: 0, who: nominator, amount: amount)
        let value = try XCTUnwrap(fetch(fixture).validators.first?.exposure.others.first)
        XCTAssertEqual(value.who, nominator)
        XCTAssertEqual(value.value, BigUInt(amount))
    }

    func testTwoPagesMergeWithoutDroppingNominators() throws {
        let fixture = try populated()
        let other = Data(repeating: 3, count: 32)
        try addPage(fixture, page: 0, who: nominator, amount: "20")
        try addPage(fixture, page: 1, who: other, amount: "30")
        let values = try XCTUnwrap(fetch(fixture).validators.first?.exposure.others)
        XCTAssertEqual(Set(values.map(\.who)), Set([nominator, other]))
        XCTAssertEqual(values.reduce(BigUInt(0)) { $0 + $1.value }, 50)
    }

    func testCachedExposureStillRefreshesCurrentPreferencesAndPages() throws {
        let fixture = try populated()
        _ = try fetch(fixture)
        let originalCount = fixture.registry.engine.keys.count
        try addPrefs(fixture, commission: "200000000", blocked: true)
        try addPage(fixture, page: 0, who: nominator, amount: "45")
        let value = try XCTUnwrap(fetch(fixture).validators.first)
        XCTAssertEqual(value.prefs.commission, 200_000_000)
        XCTAssertTrue(value.prefs.blocked)
        XCTAssertEqual(value.exposure.others.first?.value, 45)
        XCTAssertEqual(fixture.registry.engine.keys.count - originalCount, 2)
    }

    func testMergedPagesRemainRankedByStakeForRewardEligibility() throws {
        let fixture = try populated()
        try addRankedPages(fixture)
        let values = try XCTUnwrap(fetch(fixture).validators.first?.exposure.others)
        XCTAssertEqual(values.map(\.value), [40, 30, 20, 5])
    }

    func testCachedOverviewAlsoRanksRefreshedPagesByStake() throws {
        let fixture = try populated()
        _ = try fetch(fixture)
        try addRankedPages(fixture)
        let values = try XCTUnwrap(fetch(fixture).validators.first?.exposure.others)
        XCTAssertEqual(values.map(\.value), [40, 30, 20, 5])
    }

    private func addRankedPages(_ fixture: EraPagingFixture) throws {
        for (page, values) in [[40, 5], [30, 20]].enumerated() {
            let key = try prefix(.erasStakersPaged) + StorageHasher.twox64Concat.hash(data: validator) +
                StorageHasher.twox64Concat.hash(data: UInt32(page).scaleEncoded())
            let others = values.enumerated().map { index, value in
                ["who": Data(repeating: UInt8(page * 2 + index + 10), count: 32).toHex(includePrefix: true),
                 "value": String(value)]
            }
            try fixture.registry.engine.put(key: key, value: [
                "others": others, "pageTotal": String(values.reduce(0, +))
            ])
        }
    }

    private func populated(includePrefs: Bool = true) throws -> EraPagingFixture {
        let fixture = try EraPagingFixture()
        let key = try prefix(.erasStakersOverview) + StorageHasher.twox64Concat.hash(data: validator)
        try fixture.registry.engine.put(key: key, value: [
            "total": "1000", "own": "100", "nominatorCount": "2", "pageCount": "2"
        ])
        if includePrefs { try addPrefs(fixture) }
        return fixture
    }

    private func addPrefs(
        _ fixture: EraPagingFixture,
        commission: String = "123456789",
        blocked: Bool = false
    ) throws {
        let key = try StorageKeyFactory().key(from: fearless.StorageCodingPath.validatorPrefs) +
            StorageHasher.twox64Concat.hash(data: validator)
        try fixture.registry.engine.put(key: key, value: ["commission": commission, "blocked": blocked])
    }

    private func addPage(_ fixture: EraPagingFixture, page: UInt32, who: Data, amount: String) throws {
        let key = try prefix(.erasStakersPaged) + StorageHasher.twox64Concat.hash(data: validator) +
            StorageHasher.twox64Concat.hash(data: page.scaleEncoded())
        try fixture.registry.engine.put(key: key, value: [
            "others": [["who": who.toHex(includePrefix: true), "value": amount]], "pageTotal": amount
        ])
    }

    private func prefix(_ path: fearless.StorageCodingPath) throws -> Data {
        try StorageKeyFactory().key(from: path) + StorageHasher.twox64Concat
            .hash(data: UInt32(7).scaleEncoded())
    }

    private func fetch(_ fixture: EraPagingFixture) throws -> EraStakersInfo {
        let done = expectation(description: "mapped snapshot")
        var result: EraStakersInfo?
        fixture.service.fetchEraStakersPaged(activeEra: 7, read: fixture.service.beginActiveEraRead()) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 2)
        return try XCTUnwrap(result, fixture.logger.errors.joined(separator: "\n"))
    }
}
