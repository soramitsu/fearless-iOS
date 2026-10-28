import XCTest
@testable import fearless

final class RelaySelectionNominationTests: XCTestCase {
    func testMissingNominationRemainsNil() throws {
        let fixture = try RelaySelectionFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.nomination(accountId: fixture.base.nominator)))
        XCTAssertEqual(fixture.storage.accountParameters, [fixture.base.nominator])
    }

    func testNominationPreservesTargetsAndSubmittedEra() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.storage.put(.nominators, value: [
            "targets": [fixture.base.second, fixture.base.first].map { $0.base64EncodedString() },
            "submittedIn": "7"
        ])
        let result = try XCTUnwrap(
            fixture
                .execute(fixture.factory.nomination(accountId: fixture.base.nominator))
        )
        XCTAssertEqual(result.targets, [fixture.base.second, fixture.base.first])
        XCTAssertEqual(result.submittedIn, 7)
    }

    func testNominationStorageFailurePropagates() throws {
        let fixture = try RelaySelectionFixture()
        fixture.storage.failure = fixture.error
        XCTAssertThrowsError(
            try fixture
                .execute(fixture.factory.nomination(accountId: fixture.base.nominator))
        ) {
            XCTAssertEqual(($0 as NSError).domain, "relay selection")
        }
    }

    func testMalformedNominationDoesNotBecomeEmptySelection() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.storage.put(.nominators, value: ["targets": [], "submittedIn": "invalid"])
        XCTAssertThrowsError(
            try fixture
                .execute(fixture.factory.nomination(accountId: fixture.base.nominator))
        )
    }

    func testMissingConnectionFailsNomination() throws {
        let fixture = try RelaySelectionFixture()
        fixture.registry.hasConnection = false
        XCTAssertThrowsError(
            try fixture
                .execute(fixture.factory.nomination(accountId: fixture.base.nominator))
        )
    }

    func testMissingRuntimeFailsNomination() throws {
        let fixture = try RelaySelectionFixture()
        fixture.registry.hasRuntime = false
        XCTAssertThrowsError(
            try fixture
                .execute(fixture.factory.nomination(accountId: fixture.base.nominator))
        )
    }

    func testSlashAfterNominationMarksOnlyMatchingValidator() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.slash(fixture.base.first, era: 8)
        try fixture.slash(fixture.base.second, era: 7)
        let result = try fixture.execute(fixture.factory.createSlashesOperation(
            for: [fixture.base.first, fixture.base.second],
            nomination: fixture.nominate([fixture.base.first, fixture.base.second])
        ))
        XCTAssertEqual(result[fixture.base.first], true)
        XCTAssertEqual(result[fixture.base.second], false)
    }

    func testEarlierSlashDoesNotInvalidateNewNomination() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.slash(fixture.base.first, era: 6)
        let result = try fixture.execute(fixture.factory.createSlashesOperation(
            for: [fixture.base.first], nomination: fixture.nominate([fixture.base.first])
        ))
        XCTAssertEqual(result[fixture.base.first], false)
    }

    func testAbsentSlashRecordIsExplicitlyFalse() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.storage.put(.slashingSpans, key: fixture.base.first, value: nil)
        let result = try fixture.execute(fixture.factory.createSlashesOperation(
            for: [fixture.base.first], nomination: fixture.nominate([fixture.base.first])
        ))
        XCTAssertEqual(result[fixture.base.first], false)
    }

    func testPreferenceLookupPreservesAccountOrderAndBlockedFlag() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.prefs(fixture.base.second, commission: "300000000", blocked: true)
        try fixture.prefs(fixture.base.first, commission: "100000000")
        let result = try fixture
            .execute(
                fixture.factory
                    .createValidatorPrefsWrapper(for: [fixture.base.second, fixture.base.first])
            )
        XCTAssertEqual(result[try fixture.base.address(fixture.base.second)]?.commission, 300_000_000)
        XCTAssertEqual(result[try fixture.base.address(fixture.base.second)]?.blocked, true)
        XCTAssertEqual(result[try fixture.base.address(fixture.base.first)]?.commission, 100_000_000)
    }

    func testMissingPreferenceDoesNotInventZeroCommission() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.storage.put(.validatorPrefs, key: fixture.base.first, value: nil)
        XCTAssertTrue(
            try fixture
                .execute(fixture.factory.createValidatorPrefsWrapper(for: [fixture.base.first])).isEmpty
        )
    }

    func testPreferenceStorageFailurePropagates() throws {
        let fixture = try RelaySelectionFixture()
        fixture.storage.failure = fixture.error
        XCTAssertThrowsError(
            try fixture
                .execute(fixture.factory.createValidatorPrefsWrapper(for: [fixture.base.first]))
        )
    }
}
