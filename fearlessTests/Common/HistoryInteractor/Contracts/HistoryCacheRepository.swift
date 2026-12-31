import Foundation
import RobinHood
@testable import fearless

final class HistoryCacheRepository: DataProviderRepositoryProtocol {
    typealias Model = SingleValueProviderObject
    private let lock = NSLock()
    private var storage: [String: Model] = [:]
    var initialReadFailure: Error?

    init(cached: AssetTransactionPageData?) throws {
        if let cached = cached {
            storage["history-contract"] = Model(
                identifier: "history-contract", payload: try JSONEncoder().encode(cached)
            )
        }
    }

    var current: Model? {
        lock.lock()
        defer { lock.unlock() }
        return storage["history-contract"]
    }

    func fetchOperation(
        by identifier: @escaping () throws -> String,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<Model?> {
        ClosureOperation {
            let key = try identifier()
            self.lock.lock()
            defer { self.lock.unlock() }
            if let failure = self.initialReadFailure { throw failure }
            return self.storage[key]
        }
    }

    func fetchOperation(
        by identifiers: @escaping () throws -> [String],
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation {
            let keys = try identifiers()
            self.lock.lock()
            defer { self.lock.unlock() }
            return keys.compactMap { self.storage[$0] }
        }
    }

    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[Model]> {
        ClosureOperation {
            self.lock.lock()
            defer { self.lock.unlock() }
            return Array(self.storage.values)
        }
    }

    func fetchOperation(by _: RepositorySliceRequest, options: RepositoryFetchOptions) -> BaseOperation<[Model]> {
        fetchAllOperation(with: options)
    }

    func saveOperation(
        _ updates: @escaping () throws -> [Model],
        _ deletes: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation {
            let items = try updates()
            let keys = try deletes()
            self.lock.lock()
            defer { self.lock.unlock() }
            keys.forEach { self.storage.removeValue(forKey: $0) }
            items.forEach { self.storage[$0.identifier] = $0 }
        }
    }

    func saveBatchOperation(
        _ updates: @escaping () throws -> [Model],
        _ deletes: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        saveOperation(updates, deletes)
    }

    func replaceOperation(_ updates: @escaping () throws -> [Model]) -> BaseOperation<Void> {
        ClosureOperation {
            let items = try updates()
            self.lock.lock()
            defer { self.lock.unlock() }
            self.storage = Dictionary(uniqueKeysWithValues: items.map { ($0.identifier, $0) })
        }
    }

    func fetchCountOperation() -> BaseOperation<Int> {
        ClosureOperation {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.storage.count
        }
    }

    func deleteAllOperation() -> BaseOperation<Void> {
        replaceOperation { [] }
    }
}
