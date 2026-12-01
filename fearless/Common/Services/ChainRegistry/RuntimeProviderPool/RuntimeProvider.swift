import Foundation
import RobinHood
import SSFUtils
import SSFModels
import SSFRuntimeCodingService

enum RuntimeProviderError: Error { case providerUnavailable }

final class RuntimeProvider {
    struct PendingRequest {
        let id: UUID
        let resultClosure: (RuntimeCoderFactoryProtocol?) -> Void
        let queue: DispatchQueue?
    }

    let chainId: ChainModel.Id
    private let chainName: String
    private let chainModel: ChainModel
    private let usedRuntimePaths: [String: [String]]
    private let snapshotOperationFactory: RuntimeSnapshotFactoryProtocol
    private let snapshotHotOperationFactory: RuntimeHotBootSnapshotFactoryProtocol?
    private let eventCenter: EventCenterProtocol
    private let operationQueue: OperationQueue
    private let logger: LoggerProtocol?
    private let timeout: TimeInterval
    private let timeoutScheduler: RuntimeProviderTimeoutScheduling
    private let mutex = NSLock()
    private var currentSnapshot: RuntimeSnapshot?
    private var requests: [PendingRequest] = []
    private var activeWrapper: BaseOperation<RuntimeSnapshot?>?
    private var readyRequest: RuntimeProviderAsyncRequest<RuntimeSnapshot>?
    private var revision = UUID()
    private var chainTypes: Data?
    private var initialChainMetadata: RuntimeMetadataItem?

    var snapshot: RuntimeSnapshot? {
        mutex.withLock { currentSnapshot }
    }

    var pendingRequests: [PendingRequest] {
        mutex.withLock { requests }
    }

    var currentWrapper: BaseOperation<RuntimeSnapshot?>? {
        mutex.withLock { activeWrapper }
    }

    /// Never wait on runtime work from inside a socket's final write boundary.
    var mutationAuthorizationSpecVersion: UInt32? {
        guard mutex.try() else { return nil }
        defer { mutex.unlock() }
        return currentSnapshot?.specVersion
    }

    init(
        chainModel: ChainModel,
        snapshotOperationFactory: RuntimeSnapshotFactoryProtocol,
        snapshotHotOperationFactory: RuntimeHotBootSnapshotFactoryProtocol?,
        eventCenter: EventCenterProtocol,
        operationQueue: OperationQueue,
        dataHasher _: StorageHasher = .twox256,
        logger: LoggerProtocol? = nil,
        repository _: AnyDataProviderRepository<RuntimeMetadataItem>,
        usedRuntimePaths: [String: [String]],
        chainMetadata: RuntimeMetadataItem?,
        chainTypes: Data?,
        coderFactoryTimeout: TimeInterval = 10,
        timeoutScheduler: RuntimeProviderTimeoutScheduling = RuntimeProviderTimeoutScheduler()
    ) {
        chainId = chainModel.chainId
        chainName = chainModel.name
        self.chainModel = chainModel
        self.snapshotOperationFactory = snapshotOperationFactory
        self.snapshotHotOperationFactory = snapshotHotOperationFactory
        self.eventCenter = eventCenter
        self.operationQueue = operationQueue
        self.logger = logger
        self.usedRuntimePaths = usedRuntimePaths
        timeout = coderFactoryTimeout
        self.timeoutScheduler = timeoutScheduler
        initialChainMetadata = chainMetadata
        self.chainTypes = AssetHubStakingRoute.runtimeTypes(for: chainModel.chainId, existing: chainTypes)

        self.operationQueue.maxConcurrentOperationCount = 10
        eventCenter.add(observer: self, dispatchIn: DispatchQueue.global())
    }

    /// Called with mutex held. Enqueue, cancellation, callbacks and event delivery happen after unlocking.
    private func makeSnapshot(hot: Bool = false) -> BaseOperation<RuntimeSnapshot?>? {
        guard let chainTypes else { return nil }
        let wrapper: BaseOperation<RuntimeSnapshot?>
        if hot {
            guard let snapshotHotOperationFactory else { return nil }
            wrapper = snapshotHotOperationFactory.createRuntimeSnapshotWrapper(
                usedRuntimePaths: usedRuntimePaths, chainTypes: chainTypes
            )
        } else {
            guard let initialChainMetadata else { return nil }
            wrapper = snapshotOperationFactory.createRuntimeSnapshotWrapper(
                chainTypes: chainTypes, chainMetadata: initialChainMetadata, usedRuntimePaths: usedRuntimePaths
            )
        }
        wrapper.completionBlock = { [weak self, weak wrapper] in
            guard let self, let wrapper else { return }
            self.handleCompletion(wrapper: wrapper)
        }
        revision = UUID()
        activeWrapper = wrapper
        return wrapper
    }

    private func handleCompletion(wrapper: BaseOperation<RuntimeSnapshot?>) {
        mutex.lock()
        guard activeWrapper === wrapper else { mutex.unlock(); return }
        activeWrapper = nil
        let ready = readyRequest
        readyRequest = nil
        let result = wrapper.result
        var publishes = false
        if case let .success(snapshot)? = result, let snapshot {
            currentSnapshot = snapshot
            publishes = true
        }
        let snapshot = currentSnapshot
        let pending = requests
        requests = []
        let publication = revision
        mutex.unlock()

        for request in pending {
            let available = mutex.withLock { revision == publication ? snapshot : nil }
            deliver(snapshot: available, to: request)
        }
        if publishes, mutex.withLock({ revision == publication }) {
            eventCenter.notify(with: RuntimeSnapshotReady(chainModel: chainModel))
        }
        guard mutex.withLock({ revision == publication }) else {
            ready?.finish(.failure(RuntimeProviderError.providerUnavailable))
            return
        }
        switch result {
        case let .success(value)?:
            if let value {
                ready?.finish(.success(value))
            } else {
                ready?.finish(.failure(RuntimeProviderError.providerUnavailable))
            }
        case let .failure(error)?:
            logger?.error("Failed to build snapshot for \(chainName): \(error)")
            ready?.finish(.failure(error))
        case nil: ready?.finish(.failure(RuntimeProviderError.providerUnavailable))
        }
    }

    private func deliver(snapshot: RuntimeSnapshot?, to request: PendingRequest) {
        let coderFactory = snapshot.map { RuntimeProviderCoderFactory(snapshot: $0) }
        dispatchInQueueWhenPossible(request.queue) { request.resultClosure(coderFactory) }
    }

    private func register(_ request: RuntimeProviderAsyncRequest<RuntimeCoderFactoryProtocol>) {
        let pending = PendingRequest(id: request.id, resultClosure: { factory in
            if let factory {
                request.finish(.success(factory))
            } else {
                request.finish(.failure(RuntimeProviderError.providerUnavailable))
            }
        }, queue: nil)
        mutex.lock()
        guard !request.isCompleted else { mutex.unlock(); return }
        let snapshot = currentSnapshot
        if snapshot == nil {
            requests.append(pending)
        }
        mutex.unlock()
        if let snapshot {
            deliver(snapshot: snapshot, to: pending)
        }
    }

    private func finishReadyRequest(_ id: UUID) {
        let wrapper = mutex.withLock { () -> BaseOperation<RuntimeSnapshot?>? in
            guard readyRequest?.id == id else { return nil }
            let wrapper = activeWrapper
            activeWrapper = nil
            readyRequest = nil
            revision = UUID()
            return wrapper
        }
        wrapper?.cancel()
    }

    private func installReadyRequest(_ request: RuntimeProviderAsyncRequest<RuntimeSnapshot>) {
        mutex.lock()
        guard !request.isCompleted else { mutex.unlock(); return }
        let previous = activeWrapper
        let previousReady = readyRequest
        let wrapper = makeSnapshot()
        if wrapper != nil {
            readyRequest = request
        }
        mutex.unlock()
        guard let wrapper else {
            request.finish(.failure(RuntimeProviderError.providerUnavailable))
            return
        }
        previous?.cancel()
        previousReady?.finish(.failure(RuntimeProviderError.providerUnavailable))
        operationQueue.addOperation(wrapper)
    }

    private func setupSnapshot(hot: Bool) {
        let wrapper = mutex.withLock { () -> BaseOperation<RuntimeSnapshot?>? in
            guard activeWrapper == nil else { return nil }
            return makeSnapshot(hot: hot)
        }
        if let wrapper {
            operationQueue.addOperation(wrapper)
        }
    }

    private func updateSnapshot(_ update: () -> Bool) {
        mutex.lock()
        guard update() else { mutex.unlock(); return }
        let previous = activeWrapper
        let previousReady = readyRequest
        activeWrapper = nil
        readyRequest = nil
        revision = UUID()
        let wrapper = makeSnapshot()
        mutex.unlock()
        previous?.cancel()
        previousReady?.finish(.failure(RuntimeProviderError.providerUnavailable))
        if let wrapper {
            operationQueue.addOperation(wrapper)
        }
    }
}

extension RuntimeProvider: RuntimeProviderProtocol {
    var runtimeSnapshot: RuntimeSnapshot? {
        snapshot
    }

    var runtimeSpecVersion: SSFRuntimeCodingService.RuntimeSpecVersion {
        runtimeSnapshot?.runtimeSpecVersion ?? RuntimeSpecVersion.defaultVersion
    }

    func setup() {
        setupSnapshot(hot: false)
    }

    func setupHot() {
        setupSnapshot(hot: true)
    }

    func readySnapshot() async throws -> RuntimeSnapshot {
        let request = RuntimeProviderAsyncRequest<RuntimeSnapshot> { [weak self] id in
            self?.finishReadyRequest(id)
        }
        return try await request.value(timeout: nil, scheduler: timeoutScheduler) {
            self.installReadyRequest(request)
        }
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        AwaitOperation { [weak self] in
            guard let self else { throw RuntimeProviderError.providerUnavailable }
            return try await self.fetchCoderFactory()
        }
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        let request = RuntimeProviderAsyncRequest<RuntimeCoderFactoryProtocol> { [weak self] id in
            guard let self else { return }
            self.mutex.withLock { self.requests.removeAll { $0.id == id } }
        }
        return try await request.value(timeout: timeout, scheduler: timeoutScheduler) { self.register(request) }
    }

    func cleanup() {
        mutex.lock()
        currentSnapshot = nil
        let previous = activeWrapper
        let previousReady = readyRequest
        let pending = requests
        activeWrapper = nil
        readyRequest = nil
        requests = []
        revision = UUID()
        mutex.unlock()
        previous?.cancel()
        previousReady?.finish(.failure(RuntimeProviderError.providerUnavailable))
        pending.forEach { deliver(snapshot: nil, to: $0) }
    }
}

extension RuntimeProvider: EventVisitorProtocol {
    func processRuntimeChainsTypesSyncCompleted(event: RuntimeChainsTypesSyncCompleted) {
        guard let chainTypes = event.versioningMap[chainId] else { return }
        updateSnapshot {
            if let previous = self.chainTypes,
               let oldJson = try? JSONDecoder().decode(JSON.self, from: previous),
               let newJson = try? JSONDecoder().decode(JSON.self, from: chainTypes),
               oldJson.runtime_id?.unsignedIntValue == newJson.runtime_id?.unsignedIntValue {
                return false
            }
            self.chainTypes = chainTypes
            return true
        }
    }

    func processRuntimeChainMetadataSyncCompleted(event: RuntimeMetadataSyncCompleted) {
        guard event.chainId == chainId else { return }
        updateSnapshot {
            guard self.initialChainMetadata != event.metadata else { return false }
            self.initialChainMetadata = event.metadata
            return true
        }

        mutex.lock()

        defer {
            mutex.unlock()
        }

        currentWrapper?.cancel()
        currentWrapper = nil

        initialChainMetadata = event.metadata
        buildSnapshot(for: event.metadata)
    }
}
