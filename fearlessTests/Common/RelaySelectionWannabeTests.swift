import XCTest
@testable import fearless

final class RelaySelectionWannabeTests: XCTestCase {
    func testCommissionUsesPerbillUnitsIndependentlyOfAssetPrecision() throws {
        let fixture = try RelaySelectionFixture()
        try fixture
            .prefs(fixture.base.first, commission: "200000000")
        let row = try XCTUnwrap(
            fixture
                .execute(fixture.factory.wannabeValidatorsOperation(for: [fixture.base.first])).first
        )
        XCTAssertEqual(row.commission, Decimal(string: "0.2"))
    }

    func testFullCommissionMapsToOneRatherThanTokenPlanks() throws {
        let fixture = try RelaySelectionFixture()
        try fixture
            .prefs(fixture.base.first, commission: "1000000000")
        let row = try XCTUnwrap(
            fixture
                .execute(fixture.factory.wannabeValidatorsOperation(for: [fixture.base.first])).first
        )
        XCTAssertEqual(row.commission, 1)
    }

    func testZeroCommissionRemainsZero() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.prefs(fixture.base.first, commission: "0")
        let row = try XCTUnwrap(
            fixture
                .execute(fixture.factory.wannabeValidatorsOperation(for: [fixture.base.first])).first
        )
        XCTAssertEqual(row.commission, 0)
    }

    func testWaitingValidatorPreservesBlockedStatusAndNoStake() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.prefs(fixture.base.first, blocked: true)
        let row = try XCTUnwrap(
            fixture
                .execute(fixture.factory.wannabeValidatorsOperation(for: [fixture.base.first])).first
        )
        XCTAssertTrue(row.blocked)
        XCTAssertNil(row.stakeInfo)
        guard case .unelected = row.myNomination else { return XCTFail("Expected waiting validator") }
    }

    func testCurrentElectedValidatorIncludesItsStake() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.prefs(fixture.base.first)
        fixture.validators = try [fixture.base.validator(fixture.base.first)]
        let row = try XCTUnwrap(
            fixture
                .execute(fixture.factory.wannabeValidatorsOperation(for: [fixture.base.first])).first
        )
        XCTAssertEqual(row.totalStake, 3)
        XCTAssertEqual(row.ownStake, 1)
        guard case .elected = row.myNomination else { return XCTFail("Expected elected validator") }
    }

    func testMissingPreferenceDropsOnlyThatValidator() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.storage.put(.validatorPrefs, key: fixture.base.first, value: nil)
        try fixture.prefs(fixture.base.second)
        let rows = try fixture
            .execute(
                fixture.factory
                    .wannabeValidatorsOperation(for: [fixture.base.first, fixture.base.second])
            )
        XCTAssertEqual(rows.map(\.address), try [fixture.base.address(fixture.base.second)])
    }

    func testIdentityAttachesToExactValidatorAddress() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.prefs(fixture.base.first)
        let identity = AccountIdentity(name: "Name", parentName: "Parent")
        fixture.identity.identities = [try fixture.base.address(fixture.base.first): identity]
        let row = try XCTUnwrap(
            fixture
                .execute(fixture.factory.wannabeValidatorsOperation(for: [fixture.base.first])).first
        )
        XCTAssertEqual(row.identity, identity)
        XCTAssertTrue(row.hasIdentity)
    }

    func testSlashesAttachOnlyToTheirValidator() throws {
        let fixture = try RelaySelectionFixture()
        try fixture.prefs(fixture.base.first)
        try fixture
            .prefs(fixture.base.second)
        try fixture.storage.put(
            .unappliedSlashes,
            value: [["validator": fixture.base.second.base64EncodedString()]]
        )
        let rows = try fixture
            .execute(
                fixture.factory
                    .wannabeValidatorsOperation(for: [fixture.base.first, fixture.base.second])
            )
        XCTAssertEqual(rows.map(\.hasSlashes), [false, true])
    }

    func testMissingConnectionProducesFailure() throws {
        let fixture = try RelaySelectionFixture()
        fixture.registry.hasConnection = false
        XCTAssertThrowsError(try fixture.execute(fixture.factory.wannabeValidatorsOperation(for: [])))
    }

    func testMissingRuntimeProducesFailure() throws {
        let fixture = try RelaySelectionFixture()
        fixture.registry.hasRuntime = false
        XCTAssertThrowsError(try fixture.execute(fixture.factory.wannabeValidatorsOperation(for: [])))
    }

    func testPreferenceFailureDoesNotReturnPartialRows() throws {
        let fixture = try RelaySelectionFixture()
        fixture.storage.failures["Validators"] = fixture.error
        XCTAssertThrowsError(
            try fixture
                .execute(fixture.factory.wannabeValidatorsOperation(for: [fixture.base.first]))
        )
    }

    func testIdentityFailureDoesNotReturnPartialRows() throws {
        let fixture = try RelaySelectionFixture()
        fixture.identity.failure = fixture.error
        XCTAssertThrowsError(
            try fixture
                .execute(fixture.factory.wannabeValidatorsOperation(for: [fixture.base.first]))
        )
    }
}
