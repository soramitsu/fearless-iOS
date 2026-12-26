import Foundation
import RobinHood

final class AwaitOperation<ResultType>: BaseOperation<ResultType>, @unchecked Sendable {
    private enum State { case ready, executing, finished }
    // Foundation can read state while holding its own operation lock. Never hold
    // stateLock across KVO notifications, cancellation, or other Foundation calls.
    private let stateLock = NSLock()
    // Serialize transitions independently; synchronous observers may reenter them.
    private let transitionLock = NSRecursiveLock()
    private var state: State = .ready
    private var isBeginning = false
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
        guard stateLock.withLock({ state == .executing }), !isCancelled else {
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
        let shouldCancel = transitionLock.withLock { () -> Bool in
            guard stateLock.withLock({ state == .executing }), !isCancelled else { return true }
            stateLock.withLock { worker = task }
            return false
        }
        if shouldCancel {
            task.cancel()
        }
    }

    override func cancel() {
        super.cancel()
        let task = transitionLock.withLock { () -> Task<Void, Never>? in
            let task = stateLock.withLock { worker }
            if stateLock.withLock({ state == .executing }) {
                finishTransition()
            }
            return task
        }
        task?.cancel()
    }

    func finish() {
        let task = transitionLock.withLock { () -> Task<Void, Never>? in
            let task = stateLock.withLock { worker }
            finishTransition()
            return task
        }
        task?.cancel()
    }

    private func beginExecution() -> Bool {
        transitionLock.lock(); defer { transitionLock.unlock() }
        guard !isBeginning, stateLock.withLock({ state == .ready }) else { return false }
        isBeginning = true
        defer { isBeginning = false }
        guard !isCancelled else { finishTransition(); return false }
        willChangeValue(forKey: "isExecuting")
        stateLock.withLock {
            if state == .ready {
                state = .executing
            }
        }
        didChangeValue(forKey: "isExecuting")
        guard !isCancelled else { finishTransition(); return false }
        return stateLock.withLock { state == .executing }
    }

    private func complete(with result: Swift.Result<ResultType, Error>) {
        transitionLock.withLock {
            guard stateLock.withLock({ state == .executing }), !isFinishing else { return }
            if !isCancelled {
                stateLock.withLock { storedResult = result }
            }
            finishTransition()
        }
    }

    // Called with transitionLock held, but never with stateLock held.
    private func finishTransition() {
        guard stateLock.withLock({ state != .finished }), !isFinishing else { return }
        isFinishing = true
        let wasExecuting = stateLock.withLock { state == .executing }
        willChangeValue(forKey: "isFinished")
        if wasExecuting {
            willChangeValue(forKey: "isExecuting")
        }
        stateLock.withLock {
            state = .finished
            worker = nil
        }
        if wasExecuting {
            didChangeValue(forKey: "isExecuting")
        }
        didChangeValue(forKey: "isFinished")
        isFinishing = false
    }
}
