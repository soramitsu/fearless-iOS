import Foundation
import XCTest
@testable import fearless

final class RuntimeProviderManualTimeout: RuntimeProviderTimeoutScheduling {
    let scheduled = XCTestExpectation(description: "Runtime timeout registered")
    private let lock = NSLock()
    private var callbacks: [() -> Void] = []
    private var cancelled: Set<Int> = []
    private var delays: [TimeInterval] = []
    var cancellationCount: Int {
        lock.withLock { cancelled.count }
    }

    var requestedDelays: [TimeInterval] {
        lock.withLock { delays }
    }

    func schedule(after delay: TimeInterval, action: @escaping () -> Void) -> () -> Void {
        let index = lock.withLock { () -> Int in
            let index = callbacks.count
            callbacks.append(action)
            delays.append(delay)
            return index
        }
        if index == 0 {
            scheduled.fulfill()
        }
        return { [weak self] in _ = self?.lock.withLock { self?.cancelled.insert(index) } }
    }

    func fire(_ index: Int = 0) {
        let callback = lock.withLock { callbacks[index] }
        // Deliberately allow already-cancelled delivery to model a callback that won dispatch admission.
        callback()
    }
}

final class RuntimeProviderAsyncAttempt<Value> {
    let finished = XCTestExpectation(description: "Runtime request returned")
    private let lock = NSLock()
    private var result: Swift.Result<Value, Error>?
    private var task: Task<Void, Never>?

    init(_ action: @escaping () async throws -> Value) {
        task = Task { [self] in
            do {
                let value = try await action()
                lock.withLock { result = .success(value) }
            } catch {
                lock.withLock { result = .failure(error) }
            }
            finished.fulfill()
        }
    }

    func cancel() {
        task?.cancel()
    }

    func value() throws -> Value {
        try lock.withLock {
            guard let result else { throw URLError(.timedOut) }
            return try result.get()
        }
    }
}
