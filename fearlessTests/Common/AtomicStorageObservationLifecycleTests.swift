import CoreData
import Foundation
import RobinHood
import XCTest
@testable import fearless

final class AtomicStorageObservationLifecycleTests: XCTestCase {
    func testSecondObserverReceivesItsSnapshotThenNewerWrite() throws {
        let fixture = try StorageObservationStartupFixture()
        let first = StorageObservationRecorder()
        let second = StorageObservationRecorder()
        defer { fixture.close(observer: first); fixture.close(observer: second) }
        try fixture.write(Data([1]))
        first.subscribe(to: fixture)
        fixture.gate.release()
        first.waitForValue(Data([1]))
        fixture.gate.holdNextRead()
        second.subscribe(to: fixture)
        XCTAssertEqual(try fixture.gate.initialItems().map(\.data), [Data([1])])
        try fixture.write(Data([2]))
        fixture.gate.release()
        first.waitForValue(Data([2]), minimumCallbacks: 2)
        second.waitForValue(Data([2]), minimumCallbacks: 2)
        XCTAssertEqual(second.changes.flatMap { $0 }.compactMap { change -> Data? in
            switch change {
            case let .insert(item), let .update(item): return item.data
            case .delete: return nil
            }
        }, [Data([1]), Data([2])])
        XCTAssertTrue(first.errors.isEmpty)
        XCTAssertTrue(second.errors.isEmpty)
    }

    func testRemoveAndReaddRejectsTheOldQueuedSnapshot() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        try fixture.write(Data([1]))
        recorder.subscribe(to: fixture)
        fixture.provider.removeObserver(recorder)
        try fixture.write(Data([2]))
        fixture.gate.holdNextRead()
        recorder.subscribe(to: fixture)
        XCTAssertEqual(try fixture.gate.initialItems().map(\.data), [Data([2])])
        fixture.gate.release()
        recorder.waitForValue(Data([2]))
        XCTAssertEqual(recorder.changes.count, 1, "The old registration must never publish to the readded owner")
        XCTAssertTrue(recorder.errors.isEmpty)
    }

    func testRemovalCancelsAlreadyQueuedDelivery() throws {
        let fixture = try StorageObservationStartupFixture()
        let owner = NSObject()
        let target = DispatchQueue(label: "test.storage.cancelled.delivery")
        let unexpected = expectation(description: "removed observer callback")
        unexpected.isInverted = true
        target.suspend()
        var targetSuspended = true
        defer {
            if targetSuspended {
                target.resume()
            }
        }
        defer { fixture.close(observer: owner) }
        fixture.provider.addObserver(
            owner,
            deliverOn: target,
            executing: { _ in unexpected.fulfill() },
            failing: { _ in unexpected.fulfill() }
        )
        XCTAssertEqual(XCTWaiter.wait(for: [fixture.gate.fetched], timeout: 2), .completed)
        fixture.gate.release()
        fixture.providerQueue.sync {}
        fixture.provider.removeObserver(owner)
        target.resume()
        targetSuspended = false
        XCTAssertEqual(XCTWaiter.wait(for: [unexpected], timeout: 2), .completed)
    }

    func testDuplicateRegistrationFailsWithoutReplacingOriginalObserver() throws {
        let fixture = try StorageObservationStartupFixture()
        let recorder = StorageObservationRecorder()
        defer { fixture.close(observer: recorder) }
        recorder.subscribe(to: fixture)
        let rejected = expectation(description: "duplicate registration rejected")
        let duplicateQueue = DispatchQueue(label: "test.storage.duplicate.failure")
        let queueKey = DispatchSpecificKey<String>()
        duplicateQueue.setSpecific(key: queueKey, value: "duplicate-invocation")
        fixture.provider.addObserver(recorder, deliverOn: duplicateQueue, executing: { _ in
            XCTFail("The duplicate must not receive a snapshot")
        }, failing: { error in
            XCTAssertEqual(DispatchQueue.getSpecific(key: queueKey), "duplicate-invocation")
            guard case DataProviderError.observerAlreadyAdded = error else {
                return XCTFail("Unexpected duplicate failure: \(error)")
            }
            rejected.fulfill()
        })
        XCTAssertEqual(XCTWaiter.wait(for: [rejected], timeout: 2), .completed)
        try fixture.write(Data([4]))
        fixture.gate.release()
        recorder.waitForValue(Data([4]), minimumCallbacks: 2)
        XCTAssertEqual(recorder.changes.count, 2)
        XCTAssertTrue(recorder.errors.isEmpty)
    }

    func testDeallocatedOwnerIsNotRetainedOrCalled() throws {
        let fixture = try StorageObservationStartupFixture()
        var owner: NSObject? = NSObject()
        weak var weakOwner = owner
        let unexpected = expectation(description: "deallocated observer callback")
        unexpected.isInverted = true
        try fixture.provider.addObserver(
            XCTUnwrap(owner),
            deliverOn: .main,
            executing: { _ in unexpected.fulfill() },
            failing: { _ in unexpected.fulfill() }
        )
        XCTAssertEqual(XCTWaiter.wait(for: [fixture.gate.fetched], timeout: 2), .completed)
        owner = nil
        XCTAssertNil(weakOwner)
        try fixture.write(Data([5]))
        fixture.gate.release()
        XCTAssertEqual(XCTWaiter.wait(for: [unexpected], timeout: 2), .completed)
    }

    func testProviderDeinitializationCancelsQueuedDelivery() throws {
        var fixture: StorageObservationStartupFixture? = try StorageObservationStartupFixture()
        weak var weakProvider: AnyObject? = fixture?.provider
        let owner = NSObject()
        let target = DispatchQueue(label: "test.storage.deinit.delivery")
        let unexpected = expectation(description: "deinitialized provider callback")
        unexpected.isInverted = true
        target.suspend()
        var targetSuspended = true
        defer {
            if targetSuspended {
                target.resume()
            }
        }
        fixture?.provider.addObserver(
            owner,
            deliverOn: target,
            executing: { _ in unexpected.fulfill() },
            failing: { _ in unexpected.fulfill() }
        )
        XCTAssertEqual(try XCTWaiter.wait(for: [XCTUnwrap(fixture).gate.fetched], timeout: 2), .completed)
        fixture?.gate.release()
        fixture?.providerQueue.sync {}
        fixture = nil
        XCTAssertNil(weakProvider)
        target.resume()
        targetSuspended = false
        XCTAssertEqual(XCTWaiter.wait(for: [unexpected], timeout: 2), .completed)
    }
}
