import Foundation
import RobinHood
import SSFModels
@testable import fearless

final class AlchemyNftRepository: DataProviderRepositoryProtocol {
    typealias Model = ChainModel
    private let lock = NSLock()
    private var response: Result<[ChainModel], Error>

    init(chains: [ChainModel]) {
        response = .success(chains)
    }

    func fail() {
        lock.withLock { response = .failure(AlchemyNftProbeError.repository) }
    }

    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[Model]> {
        ClosureOperation { try self.lock.withLock { try self.response.get() } }
    }

    func fetchOperation(
        by _: @escaping () throws -> [String],
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[Model]> {
        ClosureOperation { throw AlchemyNftProbeError.unexpectedIO }
    }

    func fetchOperation(
        by _: @escaping () throws -> String,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<Model?> {
        ClosureOperation { throw AlchemyNftProbeError.unexpectedIO }
    }

    func fetchOperation(by _: RepositorySliceRequest, options _: RepositoryFetchOptions) -> BaseOperation<[Model]> {
        ClosureOperation { throw AlchemyNftProbeError.unexpectedIO }
    }

    func saveOperation(_: @escaping () throws -> [Model], _: @escaping () throws -> [String]) -> BaseOperation<Void> {
        ClosureOperation { throw AlchemyNftProbeError.unexpectedIO }
    }

    func saveBatchOperation(
        _: @escaping () throws -> [Model],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation { throw AlchemyNftProbeError.unexpectedIO }
    }

    func replaceOperation(_: @escaping () throws -> [Model]) -> BaseOperation<Void> {
        ClosureOperation { throw AlchemyNftProbeError.unexpectedIO }
    }

    func fetchCountOperation() -> BaseOperation<Int> {
        ClosureOperation { throw AlchemyNftProbeError.unexpectedIO }
    }

    func deleteAllOperation() -> BaseOperation<Void> {
        ClosureOperation { throw AlchemyNftProbeError.unexpectedIO }
    }
}

final class AlchemyNftLogger: LoggerProtocol {
    private let lock = NSLock()
    private var errors = 0
    var errorCount: Int {
        lock.withLock { errors }
    }

    func error(message _: String, file _: String, function _: String, line _: Int) {
        lock.withLock { errors += 1 }
    }

    func customError(error _: Error, file _: String, function _: String, line _: Int) {
        lock.withLock { errors += 1 }
    }

    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func warning(message _: String, file _: String, function _: String, line _: Int) {}
}
