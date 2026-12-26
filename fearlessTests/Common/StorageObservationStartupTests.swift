import Foundation
import XCTest
@testable import fearless

final class StorageObservationStartupTests: XCTestCase {
    func testValueSavedBeforeInitialReadIsDelivered() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        let value = Data([1])
        try fixture.write(value)
        recorder.subscribe(to: fixture)
        XCTAssertEqual(try fixture.gate.initialItems().map(\.data), [value])
        fixture.gate.release()
        recorder.waitForValue(value)
        XCTAssertEqual(recorder.current?.data, value)
        XCTAssertTrue(recorder.errors.isEmpty)
    }

    func testInsertBetweenInitialReadAndRegistrationIsDelivered() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        recorder.subscribe(to: fixture)
        XCTAssertTrue(try fixture.gate.initialItems().isEmpty)
        let value = Data([2])
        try fixture.write(value)
        fixture.gate.release()
        recorder.waitForValue(value, minimumCallbacks: 2)
        XCTAssertEqual(recorder.current?.data, value, "A successful save must survive observer startup")
        XCTAssertTrue(recorder.errors.isEmpty)
    }

    func testUpdateBetweenInitialReadAndRegistrationSupersedesOldSnapshot() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        try fixture.write(Data([1]))
        recorder.subscribe(to: fixture)
        XCTAssertEqual(try fixture.gate.initialItems().map(\.data), [Data([1])])
        try fixture.write(Data([2]))
        fixture.gate.release()
        recorder.waitForValue(Data([2]), minimumCallbacks: 2)
        XCTAssertEqual(recorder.current?.data, Data([2]), "The initial snapshot must not restore stale storage")
        XCTAssertTrue(recorder.errors.isEmpty)
    }

    func testDeletionBetweenInitialReadAndRegistrationDoesNotResurrectItem() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        try fixture.write(Data([1]))
        recorder.subscribe(to: fixture)
        XCTAssertEqual(try fixture.gate.initialItems().count, 1)
        try fixture.write(nil)
        fixture.gate.release()
        recorder.waitForValue(nil, minimumCallbacks: 2)
        XCTAssertNil(recorder.current, "A deleted item must not be resurrected by the held initial snapshot")
        XCTAssertTrue(recorder.errors.isEmpty)
    }

    func testValueSavedAfterRegistrationIsDelivered() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        recorder.subscribe(to: fixture)
        fixture.gate.release()
        recorder.waitForValue(nil)
        XCTAssertFalse(recorder.changes.isEmpty)
        XCTAssertNil(recorder.current)
        try fixture.write(Data([3]))
        recorder.waitForValue(Data([3]), minimumCallbacks: 2)
        XCTAssertEqual(recorder.current?.data, Data([3]))
        XCTAssertTrue(recorder.errors.isEmpty)
    }
}
