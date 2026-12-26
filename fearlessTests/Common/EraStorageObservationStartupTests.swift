import XCTest
@testable import fearless

final class EraStorageObservationStartupTests: XCTestCase {
    func testStoredEraBeforeSetupCompletesRealValidatorSnapshot() throws {
        let fixture = try EraStorageObservationStartupFixture()
        defer { fixture.close() }
        try fixture.writeEra(7)
        try fixture.setupAndHoldInitialRead()
        XCTAssertEqual(try fixture.storage.gate.initialItems().count, 1)
        fixture.storage.gate.release()
        let result = try fixture.fetchSnapshot()
        XCTAssertEqual(result.activeEra, 7)
        XCTAssertTrue(result.validators.isEmpty)
        XCTAssertEqual(fixture.registry.engine.keys.count, 3)
        XCTAssertTrue(fixture.logger.errors.isEmpty)
    }

    func testEraSavedDuringProviderStartupCompletesRealValidatorSnapshot() throws {
        let fixture = try EraStorageObservationStartupFixture()
        defer { fixture.close() }
        try fixture.setupAndHoldInitialRead()
        XCTAssertTrue(try fixture.storage.gate.initialItems().isEmpty)
        try fixture.writeEra(8)
        fixture.storage.gate.release()
        let result = try fixture.fetchSnapshot()
        XCTAssertEqual(result.activeEra, 8)
        XCTAssertTrue(result.validators.isEmpty)
        XCTAssertEqual(fixture.registry.engine.keys.count, 3)
        XCTAssertTrue(fixture.logger.errors.isEmpty)
    }

    func testEraSavedAfterObserverRegistrationCompletesRealValidatorSnapshot() throws {
        let fixture = try EraStorageObservationStartupFixture()
        defer { fixture.close() }
        try fixture.setupAndHoldInitialRead()
        fixture.storage.gate.release()
        fixture.storage.drain()
        try fixture.writeEra(9)
        let result = try fixture.fetchSnapshot()
        XCTAssertEqual(result.activeEra, 9)
        XCTAssertTrue(result.validators.isEmpty)
        XCTAssertEqual(fixture.registry.engine.keys.count, 3)
        XCTAssertTrue(fixture.logger.errors.isEmpty)
    }
}
