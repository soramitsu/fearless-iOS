import Foundation
import RobinHood

final class AwaitOperation<ResultType>: BaseOperation<ResultType>, @unchecked Sendable {
    private enum State { case ready, executing, finished }
    // KVO observers may synchronously read state or cancel the operation during notifications.
    private let stateLock = NSRecursiveLock()
    private var state: State = .ready
    private var isFinishing = false
    private var worker: Task<Void, Never>?
    private var storedResult: Swift.Result<ResultType, Error>?

    override var isAsynchronous: Bool {
        true
    }

    override var isExecuting: Bool {
        stateLock.withLock { state == .executing }
    }

    override var isFinished: Bool {
        stateLock.withLock { state == .finished }
    }

    override var result: Swift.Result<ResultType, Error>? {
        get { stateLock.withLock { storedResult } }
        set { stateLock.withLock { storedResult = newValue } }
    }

    let closure: () async throws -> ResultType

    init(closure: @escaping () async throws -> ResultType) {
        self.closure = closure
    }

    override func start() {
        main()
    }

    override func main() {
        guard beginExecution() else { return }
        super.main()
        guard stateLock.withLock({ state == .executing && !isCancelled }) else {
            finish()
            return
        }
        guard result == nil else { finish(); return }
        let action = closure
        let task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let value = try await action()
                self?.complete(with: .success(value))
            } catch {
                self?.complete(with: .failure(error))
            }
        }
        let shouldCancel = stateLock.withLock { () -> Bool in
            guard state == .executing, !isCancelled else { return true }
            worker = task
            return false
        }
        if shouldCancel {
            task.cancel()
        }
    }

    override func cancel() {
        super.cancel()
        let task = stateLock.withLock { () -> Task<Void, Never>? in
            let task = worker
            if state == .executing {
                finishLocked()
            }
            return task
        }
        task?.cancel()
    }

    func finish() {
        let task = stateLock.withLock { () -> Task<Void, Never>? in
            let task = worker
            finishLocked()
            return task
        }
        task?.cancel()
    }

    private func beginExecution() -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        guard state == .ready else { return false }
        guard !isCancelled else { finishLocked(); return false }
        willChangeValue(forKey: "isExecuting")
        if state == .ready {
            state = .executing
        }
        didChangeValue(forKey: "isExecuting")
        guard !isCancelled else { finishLocked(); return false }
        return state == .executing
    }

    private func complete(with result: Swift.Result<ResultType, Error>) {
        stateLock.withLock {
            guard state == .executing, !isFinishing else { return }
            if !isCancelled {
                storedResult = result
            }
            finishLocked()
        }
    }

    private func finishLocked() {
        guard state != .finished, !isFinishing else { return }
        isFinishing = true
        let wasExecuting = state == .executing
        willChangeValue(forKey: "isFinished")
        if wasExecuting {
            willChangeValue(forKey: "isExecuting")
        }
        state = .finished
        worker = nil
        if wasExecuting {
            didChangeValue(forKey: "isExecuting")
        }
        didChangeValue(forKey: "isFinished")
        isFinishing = false
    }
}
