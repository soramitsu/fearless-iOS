import Foundation
import RobinHood

final class AlchemyNftOperationTask<Value>: @unchecked Sendable {
    private let operation: BaseOperation<Value>
    private let lock = NSLock()
    private var result: Result<Value, Error>?
    private var continuation: CheckedContinuation<Value, Error>?

    init(operation: BaseOperation<Value>) {
        self.operation = operation
    }

    func execute(on queue: OperationQueue) async throws -> Value {
        try Task.checkCancellation()
        if let result = operation.result {
            return try result.get()
        }
        let value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                operation.completionBlock = { [weak self] in
                    guard let self else { return }
                    self.finish(Result { try self.operation.extractNoCancellableResultData() })
                }
                install(continuation)
                queue.addOperation(operation)
            }
        } onCancel: {
            self.finish(.failure(CancellationError()))
            self.operation.cancel()
        }
        try Task.checkCancellation()
        return value
    }

    private func install(_ continuation: CheckedContinuation<Value, Error>) {
        let completed = lock.withLock { () -> Result<Value, Error>? in
            guard let result else {
                self.continuation = continuation
                return nil
            }
            return result
        }
        if let completed {
            continuation.resume(with: completed)
        }
    }

    private func finish(_ result: Result<Value, Error>) {
        let pending = lock.withLock { () -> CheckedContinuation<Value, Error>? in
            guard self.result == nil else { return nil }
            self.result = result
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(with: result)
    }
}
