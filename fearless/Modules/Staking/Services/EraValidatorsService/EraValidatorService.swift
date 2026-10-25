import Foundation
import RobinHood
import SSFUtils
import SSFModels

enum EraValidatorServiceError: Error {
    case unsuppotedStoragePath(_ path: StorageCodingPath)
    case unexpectedInfo
    case missingEngine
}

final class EraValidatorService {
    static let queueLabelPrefix = "jp.co.fearless.recvalidators"

    private struct PendingRequest {
        let resultClosure: (Result<EraStakersInfo, Error>) -> Void
        let queue: DispatchQueue?
    }

    let syncQueue = DispatchQueue(
        label: "\(queueLabelPrefix).\(UUID().uuidString)",
        qos: .userInitiated
    )

    private(set) var activeEra: UInt32?
    private var subscriptionObserver: NSObject?
    private var isActive: Bool = false
    /// Set by `throttle()` until the next `setup()`: nothing will answer a request then.
    private var hasStopped = false
    /// Advanced for every provider value and stop; subscription ownership is tracked separately.
    private(set) var loadGeneration = 0
    /// Why the load failed before any snapshot, until another active era starts a new attempt: a request
    /// made meanwhile is answered with it instead of waiting for a snapshot nothing is fetching.
    private var loadFailure: Error?

    private var snapshot: EraStakersInfo?
    private var eraDataProvider: StreamableProvider<ChainStorageItem>?
    private var pendingRequests: [PendingRequest] = []

    let chain: ChainModel
    let storageFacade: StorageFacadeProtocol
    let providerFactory: SubstrateDataProviderFactoryProtocol
    let operationManager: OperationManagerProtocol
    let eventCenter: EventCenterProtocol
    let chainRegistry: ChainRegistryProtocol
    let logger: LoggerProtocol?

    var chainId: ChainModel.Id {
        chain.chainId
    }

    init(
        chain: ChainModel,
        storageFacade: StorageFacadeProtocol,
        providerFactory: SubstrateDataProviderFactoryProtocol,
        operationManager: OperationManagerProtocol,
        eventCenter: EventCenterProtocol,
        chainRegistry: ChainRegistryProtocol,
        logger: LoggerProtocol? = nil
    ) {
        self.chain = chain
        self.storageFacade = storageFacade
        self.providerFactory = providerFactory
        self.operationManager = operationManager
        self.eventCenter = eventCenter
        self.chainRegistry = chainRegistry
        self.logger = logger
    }

    deinit {
        pendingRequests.forEach { fail($0, with: StakingServiceError.stopped) }
    }

    /// Runs on `syncQueue`. Dropped when another attempt or a stop supersedes `generation`.
    func didReceiveSnapshot(_ snapshot: EraStakersInfo, generation: Int) {
        guard generation == loadGeneration else {
            return
        }

        logger?.debug("Attempt fulfill pendings \(pendingRequests.count)")

        self.snapshot = snapshot
        loadFailure = nil

        if !pendingRequests.isEmpty {
            let requests = pendingRequests
            pendingRequests = []

            requests.forEach { deliver(snapshot: snapshot, to: $0) }

            logger?.debug("Fulfilled pendings")
        }

        DispatchQueue.main.async {
            let event = EraStakersInfoChanged()
            self.eventCenter.notify(with: event)
        }
    }

    func didReceiveActiveEra(_ era: UInt32) {
        activeEra = era
    }

    /// Runs on `syncQueue`. The load of `generation` ended without a snapshot: the requests waiting for one, and
    /// those made before another attempt begins, are answered with `error`. A snapshot already loaded keeps
    /// answering requests.
    func didFailLoad(_ error: Error, generation: Int) {
        logger?.error("Era stakers load failed: \(error)")

        guard generation == loadGeneration, snapshot == nil else {
            return
        }

        loadFailure = error
        failPendingRequests(with: error)
    }

    /// The requests still waiting for a first snapshot, read on `syncQueue` in order with everything else; never
    /// read it there.
    var waitingRequestCount: Int {
        syncQueue.sync { pendingRequests.count }
    }

    /// Runs on `syncQueue`, as everything that reads or changes the pending requests.
    private func fetchInfoFactory(
        runCompletionIn queue: DispatchQueue?,
        executing closure: @escaping (Result<EraStakersInfo, Error>) -> Void
    ) {
        let request = PendingRequest(resultClosure: closure, queue: queue)

        if let snapshot = snapshot {
            deliver(snapshot: snapshot, to: request)
        } else if hasStopped {
            fail(request, with: StakingServiceError.stopped)
        } else if let loadFailure {
            fail(request, with: loadFailure)
        } else {
            pendingRequests.append(request)
        }
    }

    private func deliver(snapshot: EraStakersInfo, to request: PendingRequest) {
        dispatchInQueueWhenPossible(request.queue) {
            request.resultClosure(.success(snapshot))
        }
    }

    private func fail(_ request: PendingRequest, with error: Error) {
        dispatchInQueueWhenPossible(request.queue) {
            request.resultClosure(.failure(error))
        }
    }

    /// Runs on `syncQueue`. Every request still waiting for a first snapshot is answered with `error`.
    private func failPendingRequests(with error: Error) {
        let requests = pendingRequests
        pendingRequests = []

        requests.forEach { fail($0, with: error) }
    }

    private func subscribe() {
        let observer = NSObject()
        subscriptionObserver = observer

        do {
            let localKey = try LocalStorageKeyFactory().createFromStoragePath(.activeEra, chainId: chainId)
            let eraDataProvider = providerFactory.createStorageProvider(for: localKey)

            let updateClosure: ([DataProviderChange<ChainStorageItem>]) -> Void = { [weak self] changes in
                let finalValue: ChainStorageItem? = changes.reduce(nil) { _, item in
                    switch item {
                    case let .insert(newItem), let .update(newItem):
                        return newItem
                    case .delete:
                        return nil
                    }
                }

                guard let self, self.subscriptionObserver === observer else {
                    return
                }

                // Another active era is another attempt: requests wait for it again.
                guard finalValue != nil else { return }
                self.loadGeneration += 1
                self.loadFailure = nil
                self.didUpdateActiveEraItem(finalValue, generation: self.loadGeneration)
            }

            let failureClosure: (Error) -> Void = { [weak self] error in
                guard let self, self.subscriptionObserver === observer else { return }
                self.loadGeneration += 1
                self.didFailLoad(error, generation: self.loadGeneration)
            }

            eraDataProvider.addObserver(
                observer,
                deliverOn: syncQueue,
                executing: updateClosure,
                failing: failureClosure,
                options: StreamableProviderObserverOptions.substrateSource()
            )

            self.eraDataProvider = eraDataProvider
        } catch {
            didFailLoad(error, generation: loadGeneration)
        }
    }

    private func unsubscribe() {
        if let observer = subscriptionObserver {
            eraDataProvider?.removeObserver(observer)
        }
        subscriptionObserver = nil
        eraDataProvider = nil
    }
}

extension EraValidatorService: EraValidatorServiceProtocol {
    func setup() {
        syncQueue.async {
            guard !self.isActive else {
                return
            }

            self.isActive = true
            self.hasStopped = false
            self.loadGeneration += 1
            self.loadFailure = nil

            self.subscribe()
        }
    }

    func throttle() {
        syncQueue.async {
            // Only an active service has anything to stop: the guard was inverted, so nothing ever stopped.
            guard self.isActive else {
                return
            }

            self.isActive = false
            self.hasStopped = true
            self.loadGeneration += 1
            self.loadFailure = nil

            self.unsubscribe()
            // Stopped, it never receives the snapshot these requests wait for.
            self.failPendingRequests(with: StakingServiceError.stopped)
        }
    }

    func fetchInfoOperation() -> BaseOperation<EraStakersInfo> {
        AwaitOperation { [weak self] in
            try await withCheckedThrowingContinuation { continuation in
                guard let self else {
                    continuation.resume(throwing: StakingServiceError.stopped)
                    return
                }

                self.syncQueue.async {
                    self.fetchInfoFactory(runCompletionIn: nil) { result in
                        continuation.resume(with: result)
                    }
                }
            }
        }
    }
}
