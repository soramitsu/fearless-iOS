import Foundation
import RobinHood
@testable import fearless

final class EthereumBalanceRepository: DataProviderRepositoryProtocol {
    typealias Model = AccountInfoStorageWrapper
    private let lock = NSLock()
    private var written: [Model] = []
    private var removed: [String] = []
    private var failure: Error?
    var rows: [Model] {
        lock.withLock { written }
    }

    var deletions: [String] {
        lock.withLock { removed }
    }

    func failSaves(with error: Error?) {
        lock.withLock { failure = error }
    }

    func saveOperation(
        _ changes: @escaping () throws -> [Model],
        _ deletions: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation {
            let rows = try changes()
            let identifiers = try deletions()
            try self.lock.withLock {
                if let failure = self.failure {
                    throw failure
                }
                self.written.append(contentsOf: rows)
                self.removed.append(contentsOf: identifiers)
            }
        }
    }

    func saveBatchOperation(
        _ changes: @escaping () throws -> [Model],
        _ deletions: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        saveOperation(changes, deletions)
    }

    func fetchOperation(by _: @escaping () throws -> [String], options _: RepositoryFetchOptions)
        -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func fetchOperation(by _: @escaping () throws -> String, options _: RepositoryFetchOptions)
        -> BaseOperation<Model?> {
        ClosureOperation { nil }
    }

    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func fetchOperation(by _: RepositorySliceRequest, options _: RepositoryFetchOptions)
        -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func replaceOperation(_: @escaping () throws -> [Model]) -> BaseOperation<Void> {
        ClosureOperation {}
    }

    func fetchCountOperation() -> BaseOperation<Int> {
        ClosureOperation { 0 }
    }

    func deleteAllOperation() -> BaseOperation<Void> {
        ClosureOperation {}
    }
}

final class EthereumBalanceOperations: OperationManagerProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private let queue = OperationQueue()
    private let completions = DispatchGroup()
    private var closed = false

    init() {
        queue.maxConcurrentOperationCount = 1
    }

    func enqueue(operations: [Operation], in _: OperationMode) {
        lock.withLock {
            guard !closed else {
                operations.forEach { $0.cancel() }
                return
            }
            let completionGroup = completions
            for operation in operations {
                let previousCompletion = operation.completionBlock
                completionGroup.enter()
                operation.completionBlock = {
                    previousCompletion?()
                    completionGroup.leave()
                }
            }
            queue.addOperations(operations, waitUntilFinished: false)
        }
    }

    func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                self.queue.waitUntilAllOperationsAreFinished()
                self.completions.wait()
                continuation.resume()
            }
        }
    }

    func close() {
        lock.withLock { closed = true }
        queue.cancelAllOperations()
        // The queue contains only in-memory repository closures, never held IO.
        queue.waitUntilAllOperationsAreFinished()
        completions.wait()
    }
}
