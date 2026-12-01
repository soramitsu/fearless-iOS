import Foundation
import RobinHood
import SSFModels
import SSFUtils

typealias RemoteSubscriptionClosure = (Result<Void, Error>) -> Void

enum RemoteSubscriptionServiceError: Error {
    case remoteKeysNotMatchLocal
}

class RemoteSubscriptionService<T: StorageWrapper> {
    struct Callback {
        let queue: DispatchQueue
        let closure: RemoteSubscriptionClosure
    }

    class Active {
        var subscriptionIds: Set<UUID>
        let container: StorageSubscriptionContainer

        init(subscriptionIds: Set<UUID>, container: StorageSubscriptionContainer) {
            self.subscriptionIds = subscriptionIds
            self.container = container
        }
    }

    class Pending {
        var subscriptionIds: Set<UUID>
        let wrapper: CompoundOperationWrapper<StorageSubscriptionContainer>
        var callbacks: [UUID: Callback]

        init(
            subscriptionIds: Set<UUID>,
            wrapper: CompoundOperationWrapper<StorageSubscriptionContainer>,
            callbacks: [UUID: Callback]
        ) {
            self.subscriptionIds = subscriptionIds
            self.wrapper = wrapper
            self.callbacks = callbacks
        }
    }

    private let chainRegistry: ChainRegistryProtocol
    private let repository: AnyDataProviderRepository<T>
    private let operationManager: OperationManagerProtocol
    private let logger: LoggerProtocol

    private var activeSubscriptions: [String: Active] = [:]
    private var pendingSubscriptions: [String: Pending] = [:]

    private let mutex = NSLock()

    private lazy var localStorageKeyFactory = LocalStorageKeyFactory()
    private lazy var remoteStorageKeyFactory = StorageKeyFactory()

    init(
        chainRegistry: ChainRegistryProtocol,
        repository: AnyDataProviderRepository<T>,
        operationManager: OperationManagerProtocol,
        logger: LoggerProtocol
    ) {
        self.chainRegistry = chainRegistry
        self.repository = repository
        self.operationManager = operationManager
        self.logger = logger
    }

    func attachToSubscription(
        with requests: [SubscriptionRequestProtocol],
        chainId: ChainModel.Id,
        cacheKey: String,
        queue: DispatchQueue?,
        closure: RemoteSubscriptionClosure?
    ) -> UUID {
        mutex.lock()
        let subscriptionId = UUID()

        if let active = activeSubscriptions[cacheKey] {
            active.subscriptionIds.insert(subscriptionId)
            mutex.unlock()
            callbackClosureIfProvided(closure, queue: queue, result: .success(()))
            return subscriptionId
        }

        if let pending = pendingSubscriptions[cacheKey] {
            pending.subscriptionIds.insert(subscriptionId)
            if let closure = closure {
                pending.callbacks[subscriptionId] = Callback(queue: queue ?? .main, closure: closure)
            }
            mutex.unlock()
            return subscriptionId
        }

        let wrapper = subscriptionOperation(using: requests, chainId: chainId)

        let pending = Pending(
            subscriptionIds: [subscriptionId],
            wrapper: wrapper,
            callbacks: [:]
        )

        wrapper.targetOperation.completionBlock = { [weak self, weak pending] in
            DispatchQueue.global(qos: .default).async {
                guard let self = self, let pending = pending else { return }
                self.mutex.lock()
                defer { self.mutex.unlock() }

                // A detached operation may finish after a new request reuses this key.
                guard self.pendingSubscriptions[cacheKey] === pending else { return }
                let result = pending.wrapper.targetOperation.result
                if case let .failure(error) = result {
                    self.logger.error("chain: \(chainId) has error: \(error)")
                }
                self.handleSubscriptionInitResult(result, cacheKey: cacheKey)
            }
        }

        if let closure = closure {
            pending.callbacks[subscriptionId] = Callback(queue: queue ?? .main, closure: closure)
        }
        let targetOperation = wrapper.targetOperation
        targetOperation.completionBlock = { [weak self, weak pending] in
            guard let pending = pending else { return }
            self?.handleSubscriptionInitResult(
                pending.wrapper.targetOperation.result,
                cacheKey: cacheKey,
                pending: pending
            )
        }
        pendingSubscriptions[cacheKey] = pending
        mutex.unlock()

        operationManager.enqueue(operations: wrapper.allOperations, in: .transient)
        return subscriptionId
    }

    func detachFromSubscription(
        _ cacheKey: String,
        subscriptionId: UUID,
        queue: DispatchQueue?,
        closure: RemoteSubscriptionClosure?
    ) {
        var retiredActive: Active?
        var retiredPending: Pending?
        mutex.lock()
        if let active = activeSubscriptions[cacheKey] {
            active.subscriptionIds.remove(subscriptionId)
            if active.subscriptionIds.isEmpty {
                retiredActive = active
                activeSubscriptions[cacheKey] = nil
            }
        } else if let pending = pendingSubscriptions[cacheKey] {
            pending.subscriptionIds.remove(subscriptionId)
            pending.callbacks[subscriptionId] = nil
            if pending.subscriptionIds.isEmpty {
                retiredPending = pending
                pendingSubscriptions[cacheKey] = nil
            }
        }
        mutex.unlock()

        retiredPending?.wrapper.cancel()
        withExtendedLifetime(retiredActive) {}
        retiredActive = nil
        callbackClosureIfProvided(closure, queue: queue ?? .main, result: .success(()))
    }

    private func subscriptionOperation(
        using requests: [SubscriptionRequestProtocol],
        chainId: ChainModel.Id
    ) -> CompoundOperationWrapper<StorageSubscriptionContainer> {
        guard let runtimeProvider = chainRegistry.getRuntimeProvider(for: chainId) else {
            return CompoundOperationWrapper.createWithError(
                ChainRegistryError.runtimeMetadaUnavailable
            )
        }

        let coderFactoryOperation = runtimeProvider.fetchCoderFactoryOperation()

        let keyEncodingWrappers: [CompoundOperationWrapper<Data>] = requests.map { request in
            let wrapper = request.createKeyEncodingWrapper(using: remoteStorageKeyFactory) {
                try coderFactoryOperation.extractNoCancellableResultData()
            }

            wrapper.addDependency(operations: [coderFactoryOperation])

            return wrapper
        }

        let containerOperation = ClosureOperation<StorageSubscriptionContainer> { [weak self] in

            guard let strongSelf = self else {
                throw BaseOperationError.unexpectedDependentResult
            }
            let remoteKeys = try keyEncodingWrappers.map { try $0.targetOperation.extractNoCancellableResultData() }
            let localKeys = requests.map(\.localKey)

            let container = try strongSelf.createContainer(
                for: chainId,
                remoteKeys: remoteKeys,
                localKeys: localKeys
            )

            return container
        }

        keyEncodingWrappers.forEach { containerOperation.addDependency($0.targetOperation) }

        let allWrapperOperations = keyEncodingWrappers.flatMap(\.allOperations)

        return CompoundOperationWrapper(
            targetOperation: containerOperation,
            dependencies: [coderFactoryOperation] + allWrapperOperations
        )
    }

    private func createContainer(
        for chainId: ChainModel.Id,
        remoteKeys: [Data],
        localKeys: [String]
    ) throws -> StorageSubscriptionContainer {
        guard remoteKeys.count == localKeys.count else {
            throw RemoteSubscriptionServiceError.remoteKeysNotMatchLocal
        }

        guard let connection = chainRegistry.getConnection(for: chainId) else {
            throw ChainRegistryError.connectionUnavailable
        }

        let subscriptions = zip(remoteKeys, localKeys).map { keysPair in
            EmptyHandlingStorageSubscription<T>(
                remoteStorageKey: keysPair.0,
                localStorageKey: keysPair.1,
                storage: repository,
                operationManager: operationManager,
                logger: logger
            )
        }

        let container = try StorageSubscriptionContainer(
            engine: connection,
            children: subscriptions,
            logger: logger
        )

        return container
    }

    private func handleSubscriptionInitResult(
        _ result: Result<StorageSubscriptionContainer, Error>?,
        cacheKey: String,
        pending: Pending
    ) {
        mutex.lock()
        guard pendingSubscriptions[cacheKey] === pending else {
            mutex.unlock()
            return
        }
        pendingSubscriptions[cacheKey] = nil
        let callbacks = Array(pending.callbacks.values)
        let completionResult: Result<Void, Error>
        switch result {
        case let .success(container):
            if !pending.subscriptionIds.isEmpty {
                activeSubscriptions[cacheKey] = Active(
                    subscriptionIds: pending.subscriptionIds,
                    container: container
                )
            }
            completionResult = .success(())
        case let .failure(error):
            completionResult = .failure(error)
        case .none:
            completionResult = .failure(BaseOperationError.parentOperationCancelled)
        }
        mutex.unlock()

        if case let .failure(error) = completionResult {
            logger.error("Subscription initialization failed: \(error)")
        }
        for callback in callbacks {
            callback.queue.async {
                callback.closure(completionResult)
            }
        }
    }
}
