import Foundation
import RobinHood
@testable import fearless

final class BackupCreateRepository: DataProviderRepositoryProtocol {
    typealias Model = fearless.MetaAccountModel
    private let lock = NSLock()
    private var recorded: [Model] = []
    var failure: Error?
    var saved: [Model] {
        lock.withLock { recorded }
    }

    func fetchOperation(
        by _: @escaping () throws -> [String], options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func fetchOperation(
        by _: @escaping () throws -> String, options _: RepositoryFetchOptions
    ) -> BaseOperation<Model?> {
        ClosureOperation { nil }
    }

    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func fetchOperation(
        by _: RepositorySliceRequest, options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation { [] }
    }

    func saveOperation(
        _ insert: @escaping () throws -> [Model], _ delete: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation {
            let items = try insert()
            _ = try delete()
            if let failure = self.failure {
                throw failure
            }
            self.lock.withLock { self.recorded.append(contentsOf: items) }
        }
    }

    func saveBatchOperation(
        _ insert: @escaping () throws -> [Model], _ delete: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        saveOperation(insert, delete)
    }

    func replaceOperation(_ items: @escaping () throws -> [Model]) -> BaseOperation<Void> {
        saveOperation(items) { [] }
    }

    func fetchCountOperation() -> BaseOperation<Int> {
        ClosureOperation { self.saved.count }
    }

    func deleteAllOperation() -> BaseOperation<Void> {
        ClosureOperation { () }
    }
}
