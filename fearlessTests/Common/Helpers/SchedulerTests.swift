import XCTest
@testable import fearless

class SchedulerTests: XCTestCase {
    func testTriggerDelivered() {
        // given

        let delay: TimeInterval = 0.1

        final class TestDelegate: fearless.SchedulerDelegate {
            let fulfill: () -> Void
            init(fulfill: @escaping () -> Void) {
                self.fulfill = fulfill
            }

            func didTrigger(scheduler _: fearless.SchedulerProtocol) {
                fulfill()
            }
        }
        let expectation = XCTestExpectation()
        let delegate = TestDelegate { expectation.fulfill() }
        let scheduler = Scheduler(with: delegate)

        // when

        scheduler.notifyAfter(delay)

        // then

        wait(for: [expectation], timeout: 10.0 * delay)
    }

    func testDelegateCanCancelSynchronouslyWithoutDeadlocking() {
        let completed = expectation(description: "delegate cancelled timer")
        let delegate = ClosureSchedulerDelegate {
            $0.cancel()
            completed.fulfill()
        }
        let scheduler = Scheduler(with: delegate)

        scheduler.notifyAfter(0)

        wait(for: [completed], timeout: 1)
    }

    func testDelegateCanScheduleTheNextNotificationSynchronously() {
        let completed = expectation(description: "second notification")
        var calls = 0
        let delegate = ClosureSchedulerDelegate { scheduler in
            calls += 1
            if calls == 1 {
                scheduler.notifyAfter(0)
            } else {
                completed.fulfill()
            }
        }
        let scheduler = Scheduler(with: delegate)

        scheduler.notifyAfter(0)

        wait(for: [completed], timeout: 1)
        XCTAssertEqual(calls, 2)
    }

    func testCallbackUsesRequestedQueueAndCanCancelThere() {
        let completed = expectation(description: "callback delivered on requested queue")
        let queue = DispatchQueue(label: "fearless.scheduler.tests")
        let key = DispatchSpecificKey<String>()
        queue.setSpecific(key: key, value: "callback")
        let delegate = ClosureSchedulerDelegate {
            XCTAssertEqual(DispatchQueue.getSpecific(key: key), "callback")
            $0.cancel()
            completed.fulfill()
        }
        let scheduler = Scheduler(with: delegate, callbackQueue: queue)

        scheduler.notifyAfter(0)

        wait(for: [completed], timeout: 1)
    }

    func testCancelSuppressesAnAlreadyQueuedCallback() {
        let queued = expectation(description: "callback queued")
        let callbacks = ControlledSchedulerCallbacks { _ in queued.fulfill() }
        var calls = 0
        let delegate = ClosureSchedulerDelegate { _ in calls += 1 }
        let scheduler = Scheduler(with: delegate, callbackDispatcher: callbacks.enqueue)
        scheduler.notifyAfter(0)
        wait(for: [queued], timeout: 1)

        scheduler.cancel()
        callbacks.runNext()

        XCTAssertEqual(calls, 0)
    }

    func testReplacementSuppressesOldQueuedCallbackAndPreservesNewTimer() {
        let firstQueued = expectation(description: "first callback queued")
        let secondQueued = expectation(description: "second callback queued")
        let callbacks = ControlledSchedulerCallbacks { count in
            if count == 1 {
                firstQueued.fulfill()
            } else {
                secondQueued.fulfill()
            }
        }
        var calls = 0
        let delegate = ClosureSchedulerDelegate { _ in calls += 1 }
        let scheduler = Scheduler(with: delegate, callbackDispatcher: callbacks.enqueue)
        scheduler.notifyAfter(0)
        wait(for: [firstQueued], timeout: 1)
        scheduler.notifyAfter(0)
        wait(for: [secondQueued], timeout: 1)

        callbacks.runNext()
        XCTAssertEqual(calls, 0)
        callbacks.runNext()
        XCTAssertEqual(calls, 1)
    }

    func testQueuedCallbackDoesNotKeepSchedulerAlive() {
        let queued = expectation(description: "callback queued")
        let callbacks = ControlledSchedulerCallbacks { _ in queued.fulfill() }
        var calls = 0
        let delegate = ClosureSchedulerDelegate { _ in calls += 1 }
        var scheduler: Scheduler? = Scheduler(with: delegate, callbackDispatcher: callbacks.enqueue)
        weak var retainedScheduler = scheduler
        scheduler?.notifyAfter(0)
        wait(for: [queued], timeout: 1)

        scheduler = nil
        XCTAssertNil(retainedScheduler)
        callbacks.runNext()

        XCTAssertEqual(calls, 0)
    }

    func testCancellingLongDelayDoesNotPreventANewImmediateNotification() {
        let completed = expectation(description: "replacement notification")
        let delegate = ClosureSchedulerDelegate { _ in completed.fulfill() }
        let scheduler = Scheduler(with: delegate)
        scheduler.notifyAfter(60)
        scheduler.cancel()

        scheduler.notifyAfter(0)

        wait(for: [completed], timeout: 1)
    }
}

private final class ClosureSchedulerDelegate: SchedulerDelegate {
    private let callback: (SchedulerProtocol) -> Void
    init(_ callback: @escaping (SchedulerProtocol) -> Void) {
        self.callback = callback
    }

    func didTrigger(scheduler: SchedulerProtocol) {
        callback(scheduler)
    }
}

private final class ControlledSchedulerCallbacks {
    private let lock = NSLock()
    private var pending: [() -> Void] = []
    private var count = 0
    private let onEnqueue: (Int) -> Void

    init(onEnqueue: @escaping (Int) -> Void) {
        self.onEnqueue = onEnqueue
    }

    func enqueue(_ callback: @escaping () -> Void) {
        lock.lock()
        pending.append(callback)
        count += 1
        let total = count
        lock.unlock()
        onEnqueue(total)
    }

    func runNext() {
        lock.lock()
        let callback = pending.isEmpty ? nil : pending.removeFirst()
        lock.unlock()
        guard let callback = callback else { return XCTFail("No callback was queued") }
        callback()
    }
}
