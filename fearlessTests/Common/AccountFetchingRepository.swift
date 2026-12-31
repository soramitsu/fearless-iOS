import RobinHood
@testable import fearless

final class AccountFetchingRepository: DataProviderRepositoryProtocol {
    typealias Model = AccountInfoStorageWrapper
    var items: [Model] = []
    var failure: Error?
    private(set) var singleKeys: [String] = []
    private(set) var bulkKeys: [[String]] = []
    func fetchOperation(
        by keys: @escaping () throws -> [String],
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation {
            let requested = try keys()
            self.bulkKeys.append(requested)
            if let failure = self.failure { throw failure }
            return self.items.filter { requested.contains($0.identifier) }
        }
    }

    func fetchOperation(
        by key: @escaping () throws -> String,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<Model?> {
        ClosureOperation {
            let requested = try key()
            self.singleKeys.append(requested)
            if let failure = self.failure { throw failure }
            return self.items.first { $0.identifier == requested }
        }
    }

    func fetchAllOperation(with _: RepositoryFetchOptions)
        -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func fetchOperation(
        by _: RepositorySliceRequest,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func saveOperation(
        _: @escaping () throws -> [Model],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation { () }
    }

    func saveBatchOperation(
        _: @escaping () throws -> [Model],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation { () }
    }

    func replaceOperation(_: @escaping () throws -> [Model]) -> BaseOperation<Void> {
        ClosureOperation { () }
    }

    func fetchCountOperation() -> BaseOperation<Int> {
        ClosureOperation { 0 }
    }

    func deleteAllOperation() -> BaseOperation<Void> {
        ClosureOperation { () }
    }
}
