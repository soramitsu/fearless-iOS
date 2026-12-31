import Foundation
import RobinHood
import XCTest
@testable import fearless

final class RemoteContractRepository<Item: RobinHood.Identifiable>: DataProviderRepositoryProtocol {
    typealias Model = Item
    private let lock = NSLock()
    private var items: [Model] = []
    var readError: Error?
    var writeError: Error?
    private var writes = 0
    var values: [Model] { lock.lock(); defer { lock.unlock() }; return items }
    var writeCount: Int { lock.lock(); defer { lock.unlock() }; return writes }
    func seed(_ values: [Model]) { lock.lock(); items = values; lock.unlock() }

    func fetchOperation(by key: @escaping () throws -> String, options _: RepositoryFetchOptions)
        -> BaseOperation<Model?> {
        ClosureOperation {
            let identifier = try key()
            self.lock.lock(); defer { self.lock.unlock() }
            if let error = self.readError { throw error }
            return self.items.first { $0.identifier == identifier }
        }
    }

    func fetchOperation(by keys: @escaping () throws -> [String], options _: RepositoryFetchOptions)
        -> BaseOperation<[Model]> {
        ClosureOperation {
            let identifiers = try keys()
            self.lock.lock(); defer { self.lock.unlock() }
            if let error = self.readError { throw error }
            return self.items.filter { identifiers.contains($0.identifier) }
        }
    }

    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[Model]> {
        ClosureOperation {
            self.lock.lock(); defer { self.lock.unlock() }
            if let error = self.readError { throw error }
            return self.items
        }
    }

    func fetchOperation(by _: RepositorySliceRequest, options: RepositoryFetchOptions) -> BaseOperation<[Model]> {
        fetchAllOperation(with: options)
    }

    func saveOperation(_ updates: @escaping () throws -> [Model], _ deletes: @escaping () throws -> [String])
        -> BaseOperation<Void> {
        ClosureOperation {
            let updated = try updates()
            let removed = try deletes()
            self.lock.lock(); defer { self.lock.unlock() }
            if let error = self.writeError { throw error }
            let updatedIds = updated.map { $0.identifier }
            self.items.removeAll { removed.contains($0.identifier) || updatedIds.contains($0.identifier) }
            self.items += updated
            self.writes += 1
        }
    }

    func saveBatchOperation(_ updates: @escaping () throws -> [Model], _ deletes: @escaping () throws -> [String])
        -> BaseOperation<Void> { saveOperation(updates, deletes) }
    func replaceOperation(_ updates: @escaping () throws -> [Model]) -> BaseOperation<Void> {
        ClosureOperation { self.seed(try updates()) }
    }

    func fetchCountOperation() -> BaseOperation<Int> { ClosureOperation { self.values.count } }
    func deleteAllOperation() -> BaseOperation<Void> { replaceOperation { [] } }
}

final class RemoteContractStashObservable: DataProviderRepositoryObservable {
    typealias Model = StashItem
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var callback: (([DataProviderChange<Model>]) -> Void)?
    let registered = XCTestExpectation(description: "Real streamable provider registered its source observer")
    func start(completionBlock: @escaping (Error?) -> Void) { completionBlock(nil) }
    func stop(completionBlock: @escaping (Error?) -> Void) { completionBlock(nil) }
    func addObserver(
        _: AnyObject,
        deliverOn queue: DispatchQueue,
        executing updateBlock: @escaping ([DataProviderChange<Model>]) -> Void
    ) {
        lock.lock(); self.queue = queue; callback = updateBlock; lock.unlock()
        registered.fulfill()
    }

    func removeObserver(_: AnyObject) { lock.lock(); callback = nil; lock.unlock() }
    func emit(_ changes: [DataProviderChange<Model>]) {
        lock.lock(); let queue = queue; let callback = callback; lock.unlock()
        queue?.async { callback?(changes) }
    }
}
