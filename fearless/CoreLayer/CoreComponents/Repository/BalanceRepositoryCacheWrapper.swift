import Foundation
import RobinHood
import SSFModels

protocol RepositoryCacheWrapper: AnyObject {
    associatedtype Value: Codable, Equatable

    func save(data: Value?, identifier: String) throws
    func save(map: [String: Value?]) throws
}

final class BalanceRepositoryCacheWrapper: RepositoryCacheWrapper {
    typealias Value = AccountInfo

    private let logger: LoggerProtocol
    private let repository: AnyDataProviderRepository<AccountInfoStorageWrapper>
    private let operationManager: OperationManagerProtocol

    private var cache: [String: Value?] = [:]
    private let lock = ReaderWriterLock()

    init(
        logger: LoggerProtocol,
        repository: AnyDataProviderRepository<AccountInfoStorageWrapper>,
        operationManager: OperationManagerProtocol
    ) {
        self.logger = logger
        self.repository = repository
        self.operationManager = operationManager
    }

    func save(data: T?, identifier: String) throws {
        // The check has to leave save(); a return inside the read closure only left the closure.
        let isUnchanged = lock.concurrentlyRead {
            cache[identifier] == data
        }

        guard !isUnchanged else {
            return
        }

        let encoded = try encoder.encode(data)

        let storageWrapper = AccountInfoStorageWrapper(identifier: identifier, data: encoded)
        save([storageWrapper])
    }

    func save(map: [String: Value?]) throws {
        let changed = lock.concurrentlyRead {
            map.filter { identifier, data in
                guard let saved = cache[identifier] else { return true }
                return saved != data
            }
        }
        guard !changed.isEmpty else { return }
        let encoder = JSONEncoder()
        let wrappers = try changed.map { identifier, data in
            let encoded = try encoder.encode(data)
            return AccountInfoStorageWrapper(identifier: identifier, data: encoded)
        }
        let operation = repository.saveOperation { wrappers } _: { [] }
        operation.completionBlock = { [weak self, weak operation] in
            guard let self, let result = operation?.result else { return }
            switch result {
            case .success:
                self.lock.exclusivelyWrite {
                    changed.forEach { identifier, data in self.cache[identifier] = .some(data) }
                }
            case let .failure(error):
                self.logger.error("Failed to persist account balance: \(error)")
            }
        }
        operationManager.enqueue(operations: [operation], in: .transient)
    }
}
