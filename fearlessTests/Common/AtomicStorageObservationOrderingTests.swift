import CoreData
import Foundation
import RobinHood
import XCTest
@testable import fearless

final class AtomicStorageObservationOrderingTests: XCTestCase {
    func testConcurrentDeliveryTargetStillReceivesSnapshotInsertUpdateDeleteInOrder() throws {
        let fixture = try StorageObservationStartupFixture()
        let owner = NSObject()
        defer { fixture.close(observer: owner) }
        let target = DispatchQueue(label: "test.storage.concurrent.delivery", attributes: .concurrent)
        let delivered = expectation(description: "four ordered storage callbacks")
        delivered.expectedFulfillmentCount = 4
        let lock = NSLock()
        var events: [String] = []
        target.suspend()
        var targetSuspended = true
        defer {
            if targetSuspended {
                target.resume()
            }
        }
        fixture.provider.addObserver(owner, deliverOn: target, executing: { changes in
            let event = changes.map { change -> String in
                switch change {
                case let .insert(item): return "insert:\(item.data.base64EncodedString())"
                case let .update(item): return "update:\(item.data.base64EncodedString())"
                case let .delete(identifier): return "delete:\(identifier)"
                }
            }.joined(separator: ",")
            lock.lock()
            events.append(event)
            lock.unlock()
            delivered.fulfill()
        }, failing: { XCTFail("Unexpected storage error: \($0)") })
        XCTAssertEqual(XCTWaiter.wait(for: [fixture.gate.fetched], timeout: 2), .completed)
        try fixture.write(Data([1]))
        try fixture.write(Data([2]))
        try fixture.write(nil)
        fixture.gate.release()
        fixture.providerQueue.sync {}
        target.resume()
        targetSuspended = false
        XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 2), .completed)
        lock.lock()
        let result = events
        lock.unlock()
        XCTAssertEqual(result, ["", "insert:AQ==", "update:Ag==", "delete:\(fixture.key)"])
    }

    func testSameSaveDeleteAndReplacementPublishesTheFinalValue() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        try fixture.write(Data([1]))
        recorder.subscribe(to: fixture)
        fixture.gate.release()
        recorder.waitForValue(Data([1]))
        let key = fixture.key
        try fixture.mutateStorage { context in
            let request = NSFetchRequest<fearless.CDChainStorageItem>(entityName: "CDChainStorageItem")
            request.predicate = NSPredicate.filterStorageItemsBy(identifier: key)
            try context.fetch(request).forEach(context.delete)
            let replacement = fearless.CDChainStorageItem(context: context)
            replacement.identifier = key
            replacement.data = Data([2])
        }
        recorder.waitForValue(Data([2]), minimumCallbacks: 2)
        XCTAssertEqual(recorder.changes.count, 2)
        guard case let .update(item) = try XCTUnwrap(recorder.changes.last?.first) else {
            return XCTFail("The atomic replacement must publish its final value")
        }
        XCTAssertEqual(item.data, Data([2]))
        XCTAssertTrue(recorder.errors.isEmpty)
    }

    func testUnrelatedKeySaveDoesNotDuplicateTheCurrentValue() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        try fixture.write(Data([1]))
        recorder.subscribe(to: fixture)
        fixture.gate.release()
        recorder.waitForValue(Data([1]))
        try fixture.mutateStorage { context in
            let unrelated = fearless.CDChainStorageItem(context: context)
            unrelated.identifier = "other-key"
            unrelated.data = Data([9])
        }
        let unexpected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            recorder.changes.count > 1 || !recorder.errors.isEmpty
        }, object: nil)
        unexpected.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [unexpected], timeout: 2), .completed)
        XCTAssertEqual(recorder.changes.count, 1)
        XCTAssertEqual(recorder.current?.data, Data([1]))
    }
}
