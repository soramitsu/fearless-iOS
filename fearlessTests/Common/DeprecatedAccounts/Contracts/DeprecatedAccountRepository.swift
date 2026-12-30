import Foundation
import RobinHood
@testable import fearless

enum DeprecatedAccountFailure: Error, Equatable {
    case repository, runtime, storage
}

final class DeprecatedAccountRepository<T: RobinHood.Identifiable>: DataProviderRepositoryProtocol {
    typealias Model = T
    let memory = InMemoryDataProviderRepository<T>()
    var failure: Error?
    private let lock = NSLock()
    private var reads = 0
    var fetchAllCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return reads
    }

    init(_ items: [T] = []) throws {
        try replace(items)
    }

    func replace(_ items: [T]) throws {
        let operation = memory.replaceOperation { items }
        operation.start()
        try operation.extractResultData(throwing: RobinHood.BaseOperationError.parentOperationCancelled)
    }

    func fetchAllOperation(with options: RepositoryFetchOptions) -> BaseOperation<[T]> {
        let underlying = memory.fetchAllOperation(with: options)
        return ClosureOperation {
            self.lock.lock()
            self.reads += 1
            self.lock.unlock()
            if let failure = self.failure {
                throw failure
            }
            underlying.start()
            return try underlying.extractResultData(throwing: RobinHood.BaseOperationError.parentOperationCancelled)
        }
    }

    func fetchOperation(by keys: @escaping () throws -> [String], options: RepositoryFetchOptions)
        -> BaseOperation<[T]> {
        memory.fetchOperation(by: keys, options: options)
    }

    func fetchOperation(by key: @escaping () throws -> String, options: RepositoryFetchOptions)
        -> BaseOperation<T?> {
        memory.fetchOperation(by: key, options: options)
    }

    func fetchOperation(by request: RepositorySliceRequest, options: RepositoryFetchOptions)
        -> BaseOperation<[T]> {
        memory.fetchOperation(by: request, options: options)
    }

    func saveOperation(_ updates: @escaping () throws -> [T], _ deletes: @escaping () throws -> [String])
        -> BaseOperation<Void> {
        memory.saveOperation(updates, deletes)
    }

    func saveBatchOperation(_ updates: @escaping () throws -> [T], _ deletes: @escaping () throws -> [String])
        -> BaseOperation<Void> {
        memory.saveBatchOperation(updates, deletes)
    }

    func replaceOperation(_ values: @escaping () throws -> [T]) -> BaseOperation<Void> {
        memory.replaceOperation(values)
    }

    func fetchCountOperation() -> BaseOperation<Int> {
        memory.fetchCountOperation()
    }

    func deleteAllOperation() -> BaseOperation<Void> {
        memory.deleteAllOperation()
    }
}
