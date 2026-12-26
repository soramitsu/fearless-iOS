import CoreData
import Foundation
import RobinHood
import XCTest
@testable import fearless

final class AtomicStorageObservationFailureTests: XCTestCase {
    func testStartupFailureIsDeliveredOnceAndExplicitRetryReadsCurrentStorage() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        fixture.gate.failNextInvocation(with: NSError(domain: "expected.storage.startup", code: 17))
        recorder.subscribe(to: fixture)
        fixture.gate.release()
        recorder.waitForErrors(1)
        let error = try XCTUnwrap(recorder.errors.first) as NSError
        XCTAssertEqual(error.domain, "expected.storage.startup")
        XCTAssertEqual(error.code, 17)
        XCTAssertTrue(recorder.changes.isEmpty)
        try fixture.write(Data([6]))
        fixture.gate.holdNextRead()
        recorder.subscribe(to: fixture)
        fixture.gate.release()
        recorder.waitForValue(Data([6]))
        XCTAssertEqual(recorder.changes.count, 1)
        XCTAssertEqual(recorder.errors.count, 1)
    }

    func testMissingContextIsAnErrorRatherThanAnEmptySnapshot() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        fixture.gate.failNextInvocation(with: nil)
        recorder.subscribe(to: fixture)
        fixture.gate.release()
        recorder.waitForErrors(1)
        guard case ChainStorageObservationError.missingContext = try XCTUnwrap(recorder.errors.first) else {
            return XCTFail("Missing context must fail explicitly")
        }
        XCTAssertTrue(recorder.changes.isEmpty)
    }

    func testMalformedInitialStorageFailsWithoutPublishingEmptySuccess() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        let key = fixture.key
        try fixture.mutateStorage { context in
            let entity = fearless.CDChainStorageItem(context: context)
            entity.identifier = key
            entity.data = nil
        }
        recorder.subscribe(to: fixture)
        fixture.gate.release()
        recorder.waitForErrors(1)
        XCTAssertTrue(recorder.errors.first is DecodingError)
        XCTAssertTrue(recorder.changes.isEmpty)
    }

    func testMalformedSavedStorageTerminatesTheObserver() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        recorder.subscribe(to: fixture)
        fixture.gate.release()
        recorder.waitForValue(nil)
        let key = fixture.key
        try fixture.mutateStorage { context in
            let entity = fearless.CDChainStorageItem(context: context)
            entity.identifier = key
            entity.data = nil
        }
        recorder.waitForErrors(1)
        XCTAssertTrue(recorder.errors.first is DecodingError)
        try fixture.write(Data([7]))
        fixture.drain()
        XCTAssertEqual(recorder.changes.count, 1, "A failed registration cannot publish a later save")
        XCTAssertEqual(recorder.errors.count, 1)
    }

    func testDuplicateStoredKeyIsReportedInsteadOfChoosingAnArbitraryRow() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        let key = fixture.key
        try fixture.mutateStorage { context in
            for value in [UInt8(1), UInt8(2)] {
                let entity = fearless.CDChainStorageItem(context: context)
                entity.identifier = key
                entity.data = Data([value])
            }
        }
        recorder.subscribe(to: fixture)
        fixture.gate.release()
        recorder.waitForErrors(1)
        guard case ChainStorageObservationError.duplicateStorageKey = try XCTUnwrap(recorder.errors.first) else {
            return XCTFail("Conflicting storage rows must fail explicitly")
        }
        XCTAssertTrue(recorder.changes.isEmpty)
    }
}
