import Foundation

protocol RuntimeProviderTimeoutScheduling {
    func schedule(after delay: TimeInterval, action: @escaping () -> Void) -> () -> Void
}

struct RuntimeProviderTimeoutScheduler: RuntimeProviderTimeoutScheduling {
    func schedule(after delay: TimeInterval, action: @escaping () -> Void) -> () -> Void {
        let work = DispatchWorkItem(block: action)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay, execute: work)
        return { work.cancel() }
    }
}

final class RuntimeProviderAsyncRequest<Value>: @unchecked Sendable {
    let id = UUID()
    private let lock = NSLock()
    private var result: Swift.Result<Value, Error>?
    private var continuation: CheckedContinuation<Value, Error>?
    private var cancelTimeout: (() -> Void)?
    private let onFinish: (UUID) -> Void

    var isCompleted: Bool {
        lock.withLock { result != nil }
    }

    init(onFinish: @escaping (UUID) -> Void) {
        self.onFinish = onFinish
    }

    func value(
        timeout: TimeInterval?, scheduler: RuntimeProviderTimeoutScheduling,
        register: () -> Void
    ) async throws -> Value {
        let value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let completed = lock.withLock { () -> Swift.Result<Value, Error>? in
                    if let result {
                        return result
                    }
                    self.continuation = continuation
                    return nil
                }
                if let completed {
                    continuation.resume(with: completed)
                    return
                }
                register()
                if let timeout, !isCompleted {
                    let cancel = scheduler.schedule(after: timeout) { [weak self] in
                        self?.finish(.failure(RuntimeProviderError.providerUnavailable))
                    }
                    let mustCancel = lock.withLock { () -> Bool in
                        guard result == nil else { return true }
                        cancelTimeout = cancel
                        return false
                    }
                    if mustCancel {
                        cancel()
                    }
                }
            }
        } onCancel: {
            self.finish(.failure(CancellationError()))
        }
        try Task.checkCancellation()
        return value
    }

    func finish(_ result: Swift.Result<Value, Error>) {
        let pending = lock.withLock { () -> (CheckedContinuation<Value, Error>?, (() -> Void)?)? in
            guard self.result == nil else { return nil }
            self.result = result
            defer { continuation = nil; cancelTimeout = nil }
            return (continuation, cancelTimeout)
        }
        guard let pending else { return }
        pending.1?()
        onFinish(id)
        pending.0?.resume(with: result)
    }
}
