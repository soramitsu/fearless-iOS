import Foundation

final class EventCenter {
    static let shared = EventCenter()

    private final class ObserverWrapper {
        weak var observer: EventVisitorProtocol?
        let dispatchQueue: DispatchQueue?

        private let lock = NSLock()
        private var isActive = true

        init(observer: EventVisitorProtocol, dispatchQueue: DispatchQueue?) {
            self.observer = observer
            self.dispatchQueue = dispatchQueue
        }

        func deactivate() {
            lock.lock()
            isActive = false
            lock.unlock()
        }

        func deliver(_ event: EventProtocol) {
            lock.lock()
            let currentObserver = isActive ? observer : nil
            lock.unlock()

            // An observer may remove itself or notify again from its callback.
            if let currentObserver = currentObserver {
                event.accept(visitor: currentObserver)
            }
        }
    }

    private let syncQueue: DispatchQueue

    private var wrappers: [ObserverWrapper] = []

    init(syncQueue: DispatchQueue? = nil) {
        self.syncQueue = syncQueue ?? DispatchQueue(label: "co.jp.soramitsu.fearless.event.center")
    }
}

extension EventCenter: EventCenterProtocol {
    func notify(with event: EventProtocol) {
        syncQueue.async {
            self.wrappers = self.wrappers.filter { $0.observer != nil }

            for wrapper in self.wrappers {
                if let queue = wrapper.dispatchQueue {
                    queue.async {
                        wrapper.deliver(event)
                    }
                } else {
                    wrapper.deliver(event)
                }
            }
        }
    }

    func add(observer: EventVisitorProtocol, dispatchIn queue: DispatchQueue?) {
        let wrapper = ObserverWrapper(observer: observer, dispatchQueue: queue)
        syncQueue.async {
            self.wrappers = self.wrappers.filter { $0.observer != nil }

            guard let observer = wrapper.observer else { return }
            if !self.wrappers.contains(where: { $0.observer === observer }) {
                self.wrappers.append(wrapper)
            }
        }
    }

    func remove(observer: EventVisitorProtocol) {
        // Some visitors unregister from deinit. Capturing the visitor in the
        // asynchronous block would retain an object whose deinit is running.
        let observerIdentifier = ObjectIdentifier(observer)

        syncQueue.async {
            self.wrappers = self.wrappers.filter { wrapper in
                guard let currentObserver = wrapper.observer else {
                    wrapper.deactivate()
                    return false
                }

                if ObjectIdentifier(currentObserver) == observerIdentifier {
                    wrapper.deactivate()
                    return false
                }

                return true
            }
        }
    }
}
