import Foundation
import RobinHood
import IrohaCrypto
import SSFUtils
import SSFModels
import SSFRuntimeCodingService

protocol PoolStakingAccountSubscriptionProtocol {
    func subscribeRemote()
}

final class PoolStakingAccountSubscription: PoolStakingAccountSubscriptionProtocol {
    struct Subscription {
        let handlers: [StorageChildSubscribing]
        let subscriptionId: UInt16
        /// The connection that opened the subscription. The registry replaces a chain's
        /// connection when the chain's nodes change, and the identifier may belong to
        /// another subscription there.
        let connection: ChainConnection
    }

    private let accountId: AccountId
    private let chainAsset: ChainAsset
    private let chainFormat: ChainFormat
    private let chainRegistry: ChainRegistryProtocol
    private let childSubscriptionFactory: ChildSubscriptionFactoryProtocol
    private let operationQueue: OperationQueue
    private let logger: LoggerProtocol?

    private let mutex = NSLock()

    private var subscription: Subscription?
    private var subscriptionGeneration = UUID()

    init(
        accountId: AccountId,
        chainAsset: ChainAsset,
        chainFormat: ChainFormat,
        chainRegistry: ChainRegistryProtocol,
        childSubscriptionFactory: ChildSubscriptionFactoryProtocol,
        operationQueue: OperationQueue,
        logger: LoggerProtocol? = nil
    ) {
        self.accountId = accountId
        self.chainAsset = chainAsset
        self.chainFormat = chainFormat
        self.chainRegistry = chainRegistry
        self.childSubscriptionFactory = childSubscriptionFactory
        self.operationQueue = operationQueue
        self.logger = logger

        subscribeRemote()
    }

    deinit {
        unsubscribeRemote()
    }

    private func unsubscribeRemote() {
        _ = beginRemoteSubscription()
    }

    private func beginRemoteSubscription() -> UUID {
        mutex.lock()

        if let subscription = subscription {
            endRemoteSubscription(subscription)
        }

        subscription = nil
        let generation = UUID()
        subscriptionGeneration = generation
        mutex.unlock()
        if let previous = previous { previous.connection.cancelForIdentifier(previous.subscriptionId) }
        return generation
    }

    /// cancelForIdentifier only withdraws an unanswered request; an established
    /// subscription keeps running on the node until it is unsubscribed.
    private func endRemoteSubscription(_ subscription: Subscription) {
        do {
            try subscription.connection.unsubsribe(subscription.subscriptionId)
        } catch {
            logger?.error("Can't unsubscribe from pool staking storage: \(error)")
        }
    }

    private func createRequest(for accountId: AccountId) throws -> [(StorageCodingPath, Data)] {
        var requests: [(StorageCodingPath, Data)] = []

        requests.append((.stakingPoolMembers, accountId))

        return requests
    }

    func subscribeRemote() {
        let generation = beginRemoteSubscription()
        mutex.lock()
        defer { mutex.unlock() }

        do {
            guard let runtimeService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) else {
                throw ChainRegistryError.runtimeMetadaUnavailable
            }

            let requests = try createRequest(for: accountId)

            let localKeyFactory = LocalStorageKeyFactory()
            let localKeys = try requests.map { request -> String in
                let storagePath = request.0
                let accountId = request.1
                let chainAssetKey = chainAsset.uniqueKey(accountId: accountId)

                let localKey = try localKeyFactory.createFromStoragePath(
                    storagePath,
                    chainAssetKey: chainAssetKey
                )

                return localKey
            }

            let codingFactoryOperation = runtimeService.fetchCoderFactoryOperation()

            let storageKeyFactory = StorageKeyFactory()

            let codingOperations: [MapKeyEncodingOperation<Data>] = requests.map { request in
                MapKeyEncodingOperation(
                    path: request.0,
                    storageKeyFactory: storageKeyFactory,
                    keyParams: [request.1]
                )
            }

            configureMapOperations(codingOperations, coderFactoryOperation: codingFactoryOperation)

            let mapOperation = ClosureOperation {
                try codingOperations.map { try $0.extractNoCancellableResultData()[0] }
            }

            codingOperations.forEach { mapOperation.addDependency($0) }

            mapOperation.completionBlock = { [weak self] in
                do {
                    let remoteKeys = try mapOperation.extractNoCancellableResultData()
                    let keysList = zip(remoteKeys, localKeys).map {
                        SubscriptionStorageKeys(remote: $0.0, local: $0.1)
                    }

                    self?.subscribeToRemote(with: keysList, generation: generation)
                } catch {
                    self?.logger?.error("Did receive error: \(error)")
                }
            }

            let operations = [codingFactoryOperation] + codingOperations + [mapOperation]

            operationQueue.addOperations(operations, waitUntilFinished: false)

        } catch {
            logger?.error("Did receive unexpected error \(error)")
        }
    }

    private func subscribeToRemote(
        with keysList: [SubscriptionStorageKeys], generation: UUID
    ) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard generation == subscriptionGeneration else { return }

        do {
            guard let connection = chainRegistry.getConnection(for: chainAsset.chain.chainId) else {
                throw ChainRegistryError.connectionUnavailable
            }

            let storageParams = keysList.map { $0.remote.toHex(includePrefix: true) }

            let updateClosure: (StorageSubscriptionUpdate) -> Void = { [weak self] update in
                self?.handleUpdate(update.params.result, generation: generation)
            }

            let failureClosure: (Error, Bool) -> Void = { [weak self] error, unsubscribed in
                self?.logger?.error("Did receive subscription error: \(error) \(unsubscribed)")
            }

            let subscriptionId = try connection.subscribe(
                RPCMethod.storageSubscribe,
                params: [storageParams],
                updateClosure: updateClosure,
                failureClosure: failureClosure
            )

            let handlers: [StorageChildSubscribing] = keysList.map { keys in
                childSubscriptionFactory.createEmptyHandlingSubscription(keys: keys)
            }

            // PoolStakingAccountUpdatingService subscribes again after init has; the
            // replaced subscription would otherwise keep running on the node.
            if let replaced = subscription {
                endRemoteSubscription(replaced)
            }

            subscription = Subscription(handlers: handlers, subscriptionId: subscriptionId, connection: connection)

        } catch {
            logger?.error("Can't subscribe to storage: \(error)")
        }
    }

    private func configureMapOperations(
        _ operations: [MapKeyEncodingOperation<Data>],
        coderFactoryOperation: BaseOperation<RuntimeCoderFactoryProtocol>
    ) {
        operations.forEach { operation in
            operation.addDependency(coderFactoryOperation)

            operation.configurationBlock = {
                do {
                    guard let result = try coderFactoryOperation.extractResultData() else {
                        operation.cancel()
                        return
                    }

                    operation.codingFactory = result

                } catch {
                    operation.result = .failure(error)
                }
            }
        }
    }

    private func handleUpdate(_ update: StorageUpdate, generation: UUID) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard generation == subscriptionGeneration, let subscription = subscription else {
            logger?.warning("Staking update received for an inactive subscription")
            return
        }

        let updateData = StorageUpdateData(update: update)

        subscription.handlers.forEach { applyHandler($0, for: updateData) }
    }

    private func applyHandler(_ handler: StorageChildSubscribing, for update: StorageUpdateData) {
        if let change = update.changes.first(where: { $0.key == handler.remoteStorageKey }) {
            handler.processUpdate(change.value, blockHash: update.blockHash)
        }
    }
}
