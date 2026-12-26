import Foundation
import RobinHood
@testable import fearless

final class WalletLocalObservableProbe: DataProviderRepositoryObservable {
    typealias Model = AccountInfoStorageWrapper
    private var queue: DispatchQueue?
    private var receive: (([DataProviderChange<Model>]) -> Void)?
    var onRegistered: (() -> Void)?
    func start(completionBlock: @escaping (Error?) -> Void) { completionBlock(nil) }
    func stop(completionBlock: @escaping (Error?) -> Void) { completionBlock(nil) }
    func addObserver(
        _: AnyObject,
        deliverOn queue: DispatchQueue,
        executing block: @escaping ([DataProviderChange<Model>]) -> Void
    ) {
        self.queue = queue
        receive = block
        onRegistered?()
    }

    func removeObserver(_: AnyObject) { receive = nil }
    func emit(_ changes: [DataProviderChange<Model>]) {
        queue?.async { self.receive?(changes) }
    }
}

final class WalletLocalRepositoryProbe: DataProviderRepositoryProtocol {
    typealias Model = AccountInfoStorageWrapper
    let base = AccountFetchingRepository()
    var failure: Error?
    var items: [Model] = []
    func fetchOperation(
        by keys: @escaping () throws -> [String],
        options: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        base.fetchOperation(by: keys, options: options)
    }

    func fetchOperation(
        by key: @escaping () throws -> String,
        options: RepositoryFetchOptions
    ) -> BaseOperation<Model?> {
        base.fetchOperation(by: key, options: options)
    }

    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[Model]> { initial() }
    func fetchOperation(
        by _: RepositorySliceRequest,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> { initial() }
    private func initial() -> BaseOperation<[Model]> {
        ClosureOperation {
            if let failure = self.failure { throw failure }
            return self.items
        }
    }

    func saveOperation(
        _ insert: @escaping () throws -> [Model],
        _ delete: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        base.saveOperation(insert, delete)
    }

    func saveBatchOperation(
        _ insert: @escaping () throws -> [Model],
        _ delete: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        base.saveBatchOperation(insert, delete)
    }

    func replaceOperation(_ items: @escaping () throws -> [Model]) -> BaseOperation<Void> { base
        .replaceOperation(items)
    }

    func fetchCountOperation() -> BaseOperation<Int> { base.fetchCountOperation() }
    func deleteAllOperation() -> BaseOperation<Void> { base.deleteAllOperation() }
}
