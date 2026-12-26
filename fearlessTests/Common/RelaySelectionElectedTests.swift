import XCTest
@testable import fearless

final class RelaySelectionElectedTests: XCTestCase {
    func testAllElectedReturnsOnlyCurrentEraValidators() throws {
        let fixture = try RelaySelectionFixture()
        fixture.validators = try [
            fixture.base.validator(fixture.base.second),
            fixture.base.validator(fixture.base.first)
        ]
        let rows = try fixture.execute(fixture.factory.allElectedOperation())
        XCTAssertEqual(
            rows.map(\.address),
            try [fixture.base.second, fixture.base.first].map(fixture.base.address)
        )
        XCTAssertEqual(rows.map(\.elected), [true, true])
        XCTAssertEqual(rows.map(\.totalStake), [3, 3])
        XCTAssertEqual(
            Set(fixture.identity.requestedAccounts),
            Set([fixture.base.first, fixture.base.second])
        )
    }

    func testAllElectedPreservesIdentityCommissionAndBlockedFlag() throws {
        let fixture = try RelaySelectionFixture()
        fixture.validators = try [fixture.base.validator(fixture.base.first, blocked: true)]
        let identity = AccountIdentity(name: "Alice", parentName: nil)
        fixture.identity.identities = [try fixture.base.address(fixture.base.first): identity]
        let row = try XCTUnwrap(fixture.execute(fixture.factory.allElectedOperation()).first)
        XCTAssertEqual(row.identity, identity)
        XCTAssertEqual(row.comission, Decimal(1) / 5)
        XCTAssertTrue(row.blocked)
        XCTAssertGreaterThan(row.stakeReturn, 0)
    }

    func testAllElectedEmptyEraRemainsEmpty() throws {
        let fixture = try RelaySelectionFixture()
        XCTAssertTrue(try fixture.execute(fixture.factory.allElectedOperation()).isEmpty)
    }

    func testAllElectedSlashStorageFailurePropagates() throws {
        let fixture = try RelaySelectionFixture()
        fixture.storage.failures["UnappliedSlashes"] = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.allElectedOperation())) {
            XCTAssertEqual(($0 as NSError).domain, "relay selection")
        }
    }

    func testAllElectedIdentityFailurePropagates() throws {
        let fixture = try RelaySelectionFixture()
        fixture.identity.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.allElectedOperation()))
    }

    func testAllElectedMissingRuntimeFails() throws {
        let fixture = try RelaySelectionFixture()
        fixture.registry.hasRuntime = false
        XCTAssertThrowsError(try fixture.execute(fixture.factory.allElectedOperation()))
    }

    func testAllElectedMissingConnectionFails() throws {
        let fixture = try RelaySelectionFixture()
        fixture.registry.hasConnection = false
        XCTAssertThrowsError(try fixture.execute(fixture.factory.allElectedOperation()))
    }

    func testSlashLookupUsesTheCurrentEraAndNeverUnsignedUnderflows() throws {
        let fixture = try RelaySelectionFixture()
        _ = try fixture.execute(fixture.factory.allElectedOperation())
        let eras = try XCTUnwrap(fixture.storage.stringParameters["UnappliedSlashes"])
        XCTAssertEqual(eras.last, "10")
        XCTAssertTrue(eras.allSatisfy { UInt32($0).map { $0 <= 10 } == true })
        XCTAssertEqual(eras.count, Set(eras).count)
    }
}
