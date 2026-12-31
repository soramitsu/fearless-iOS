import Foundation

protocol SchedulerProtocol: AnyObject {
    func notifyAfter(_ seconds: TimeInterval)
    func cancel()
}

protocol SchedulerDelegate: AnyObject {
    func didTrigger(scheduler: SchedulerProtocol)
}

final class Scheduler: NSObject, SchedulerProtocol {
    weak var delegate: SchedulerDelegate?

    let callbackQueue: DispatchQueue?
    private let callbackDispatcher: ((@escaping () -> Void) -> Void)?

    private var lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var notification: UUID?

    init(
        with delegate: SchedulerDelegate,
        callbackQueue: DispatchQueue? = nil,
        callbackDispatcher: ((@escaping () -> Void) -> Void)? = nil
    ) {
        self.delegate = delegate
        self.callbackQueue = callbackQueue
        self.callbackDispatcher = callbackDispatcher

        super.init()
    }

    deinit {
        cancel()
    }

    func notifyAfter(_ seconds: TimeInterval) {
        lock.lock()

        defer {
            lock.unlock()
        }

        clearTimer()
        let notification = UUID()
        self.notification = notification

        timer = DispatchSource.makeTimerSource()
        timer?.schedule(
            deadline: .now() + .milliseconds(Int(1000.0 * seconds)),
            repeating: DispatchTimeInterval.never
        )
        timer?.setEventHandler { [weak self] in
            self?.handleTrigger(notification: notification)
        }

        timer?.resume()
    }

    func cancel() {
        lock.lock()

        defer {
            lock.unlock()
        }

        notification = nil
        clearTimer()
    }

    private func clearTimer() {
        timer?.setEventHandler {}
        timer?.cancel()
        timer = nil
    }

    private func handleTrigger(notification: UUID) {
        lock.lock()
        guard self.notification == notification else {
            lock.unlock()
            return
        }
        timer = nil
        lock.unlock()

        let deliver = { [weak self] in self?.deliver(notification: notification) }
        if let callbackDispatcher = callbackDispatcher {
            callbackDispatcher { deliver() }
        } else if let callbackQueue = callbackQueue {
            callbackQueue.async { deliver() }
        } else {
            deliver()
        }
    }

    private func deliver(notification: UUID) {
        lock.lock()
        guard self.notification == notification else {
            lock.unlock()
            return
        }
        self.notification = nil
        let delegate = delegate
        lock.unlock()

        // Delegate work can cancel or schedule another notification synchronously.
        delegate?.didTrigger(scheduler: self)
    }
}
