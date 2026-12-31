import RobinHood
@testable import fearless

final class ExplorerHistoryRepository: DataProviderRepositoryProtocol {
    typealias Model = TransactionHistoryItem
    var items: [Model] = []
    var failure: Error?
    private(set) var fetches = 0
    private(set) var deleted: [String] = []
    func fetchOperation(
        by _: @escaping () throws -> [String],
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func fetchOperation(
        by _: @escaping () throws -> String,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<Model?> {
        ClosureOperation { nil }
    }

    func fetchAllOperation(with _: RepositoryFetchOptions)
        -> BaseOperation<[Model]> {
        ClosureOperation {
            self.fetches += 1
            if let failure = self.failure { throw failure }
            return self.items
        }
    }

    func fetchOperation(
        by _: RepositorySliceRequest,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func saveOperation(
        _: @escaping () throws -> [Model],
        _ identifiers: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation {
            self.deleted += try identifiers()
        }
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
