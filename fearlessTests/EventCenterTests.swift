import XCTest
@testable import fearless

final class EventCenterTests: XCTestCase {
    private let syncQueue = DispatchQueue(label: "EventCenterTests.sync")
    private let deliveryQueue = DispatchQueue(label: "EventCenterTests.delivery")

    func testPendingRegistrationDoesNotRetainObserver() throws {
        let center = EventCenter(syncQueue: syncQueue)
        var observer: RecordingVisitor? = RecordingVisitor()
        weak var weakObserver = observer
        syncQueue.suspend()
        try center.add(observer: XCTUnwrap(observer))

        observer = nil

        XCTAssertNil(weakObserver)
        syncQueue.resume()
        syncQueue.sync {}
    }

    func testQueuedNotificationDoesNotRetainObserver() throws {
        let center = EventCenter(syncQueue: syncQueue)
        var observer: RecordingVisitor? = RecordingVisitor()
        weak var weakObserver = observer
        try center.add(observer: XCTUnwrap(observer), dispatchIn: deliveryQueue)
        syncQueue.sync {}
        deliveryQueue.suspend()
        center.notify(with: PricesUpdated())
        syncQueue.sync {}

        observer = nil

        XCTAssertNil(weakObserver)
        deliveryQueue.resume()
        deliveryQueue.sync {}
    }

    func testRemovedObserverDoesNotReceiveQueuedNotification() {
        let center = EventCenter(syncQueue: syncQueue)
        let observer = RecordingVisitor()
        center.add(observer: observer, dispatchIn: deliveryQueue)
        deliveryQueue.suspend()
        center.notify(with: PricesUpdated())
        center.remove(observer: observer)
        syncQueue.sync {}

        deliveryQueue.resume()
        deliveryQueue.sync {}

        XCTAssertEqual(observer.received, [])
    }

    func testReRegistrationDoesNotReviveOldQueuedNotification() {
        let center = EventCenter(syncQueue: syncQueue)
        let observer = RecordingVisitor()
        center.add(observer: observer, dispatchIn: deliveryQueue)
        deliveryQueue.suspend()
        center.notify(with: PricesUpdated())
        center.remove(observer: observer)
        center.add(observer: observer, dispatchIn: deliveryQueue)
        center.notify(with: LogoutEvent())
        syncQueue.sync {}

        deliveryQueue.resume()
        deliveryQueue.sync {}

        XCTAssertEqual(observer.received, ["logout"])
    }

    func testDuplicateRegistrationDeliversOnlyOnce() {
        let center = EventCenter(syncQueue: syncQueue)
        let observer = RecordingVisitor()
        center.add(observer: observer)
        center.add(observer: observer)
        center.notify(with: PricesUpdated())
        syncQueue.sync {}

        XCTAssertEqual(observer.received, ["prices"])
    }

    func testRemovalOnlyCancelsTheMatchingObserver() {
        let center = EventCenter(syncQueue: syncQueue)
        let removed = RecordingVisitor()
        let remaining = RecordingVisitor()
        center.add(observer: removed, dispatchIn: deliveryQueue)
        center.add(observer: remaining, dispatchIn: deliveryQueue)
        deliveryQueue.suspend()
        center.notify(with: PricesUpdated())
        center.remove(observer: removed)
        syncQueue.sync {}

        deliveryQueue.resume()
        deliveryQueue.sync {}

        XCTAssertEqual(removed.received, [])
        XCTAssertEqual(remaining.received, ["prices"])
    }

    func testNotificationsKeepTheirOrderOnSerialDeliveryQueue() {
        let center = EventCenter(syncQueue: syncQueue)
        let observer = RecordingVisitor()
        center.add(observer: observer, dispatchIn: deliveryQueue)
        center.notify(with: PricesUpdated())
        center.notify(with: LogoutEvent())
        center.notify(with: PricesUpdated())
        syncQueue.sync {}
        deliveryQueue.sync {}

        XCTAssertEqual(observer.received, ["prices", "logout", "prices"])
    }

    func testObserverUsesRequestedDeliveryQueue() {
        let center = EventCenter(syncQueue: syncQueue)
        let observer = RecordingVisitor()
        let key = DispatchSpecificKey<String>()
        deliveryQueue.setSpecific(key: key, value: "delivery")
        observer.onPrices = { XCTAssertEqual(DispatchQueue.getSpecific(key: key), "delivery") }
        center.add(observer: observer, dispatchIn: deliveryQueue)
        center.notify(with: PricesUpdated())
        syncQueue.sync {}
        deliveryQueue.sync {}

        XCTAssertEqual(observer.received, ["prices"])
    }

    func testObserverCanRemoveItselfAndNotifyReentrantly() {
        let center = EventCenter(syncQueue: syncQueue)
        let observer = RecordingVisitor()
        let other = RecordingVisitor()
        observer.onPrices = { [weak observer] in
            guard let observer = observer else { return }
            center.remove(observer: observer)
            center.notify(with: LogoutEvent())
        }
        center.add(observer: observer)
        center.add(observer: other)
        center.notify(with: PricesUpdated())
        syncQueue.sync {}
        syncQueue.sync {}

        XCTAssertEqual(observer.received, ["prices"])
        XCTAssertEqual(other.received, ["prices", "logout"])
    }

    func testDeliveryOnTheSynchronizationQueueDoesNotDeadlock() {
        let center = EventCenter(syncQueue: syncQueue)
        let observer = RecordingVisitor()
        let delivered = expectation(description: "same queue callback")
        observer.onPrices = { delivered.fulfill() }
        center.add(observer: observer, dispatchIn: syncQueue)
        center.notify(with: PricesUpdated())

        waitForExpectations(timeout: 1)

        XCTAssertEqual(observer.received, ["prices"])
    }

    func testObserverMayUnregisterFromDeinit() throws {
        let center = EventCenter(syncQueue: syncQueue)
        var observer: RecordingVisitor? = RecordingVisitor()
        observer?.centerToRemoveFrom = center
        weak var weakObserver = observer
        try center.add(observer: XCTUnwrap(observer))
        syncQueue.sync {}

        observer = nil
        syncQueue.sync {}
        center.notify(with: PricesUpdated())
        syncQueue.sync {}

        XCTAssertNil(weakObserver)
    }

    func testRemovingAnUnregisteredObserverDoesNotAffectExistingRegistration() {
        let center = EventCenter(syncQueue: syncQueue)
        let observer = RecordingVisitor()
        let unregistered = RecordingVisitor()
        center.add(observer: observer)
        center.remove(observer: unregistered)
        center.notify(with: PricesUpdated())
        syncQueue.sync {}

        XCTAssertEqual(observer.received, ["prices"])
    }
}

private final class RecordingVisitor: EventVisitorProtocol {
    var received: [String] = []
    var onPrices: (() -> Void)?
    var centerToRemoveFrom: EventCenter?

    func processPricesUpdated() {
        received.append("prices")
        onPrices?()
    }

    func processLogout() {
        received.append("logout")
    }

    deinit {
        centerToRemoveFrom?.remove(observer: self)
    }
}
