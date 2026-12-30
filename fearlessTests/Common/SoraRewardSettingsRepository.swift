import RobinHood
@testable import fearless

final class SoraRewardSettingsRepository: DataProviderRepositoryProtocol {
    typealias Model = PolkaswapRemoteSettings
    var models: [Model] = []
    var failure: Error?
    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[Model]> {
        ClosureOperation { if let error = self.failure { throw error }; return self.models }
    }

    func fetchOperation(
        by _: @escaping () throws -> [String],
        options: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> { fetchAllOperation(with: options) }
    func fetchOperation(
        by _: @escaping () throws -> String,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<Model?> { ClosureOperation { self.models.first } }
    func fetchOperation(
        by _: RepositorySliceRequest,
        options: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> { fetchAllOperation(with: options) }
    func saveOperation(
        _: @escaping () throws -> [Model],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> { ClosureOperation { () } }
    func saveBatchOperation(
        _: @escaping () throws -> [Model],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> { ClosureOperation { () } }
    func replaceOperation(_: @escaping () throws -> [Model]) -> BaseOperation<Void> { ClosureOperation { () }
    }

    func fetchCountOperation() -> BaseOperation<Int> { ClosureOperation { self.models.count } }
    func deleteAllOperation() -> BaseOperation<Void> { ClosureOperation { () } }
}
