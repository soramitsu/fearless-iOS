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
    private var isActive: Bool = false
    /// Set by `throttle()` until the next `setup()`: nothing will answer a request then.
    private var hasStopped = false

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

    func didReceiveSnapshot(_ snapshot: EraStakersInfo) {
        logger?.debug("Attempt fulfill pendings \(pendingRequests.count)")

        self.snapshot = snapshot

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

                self?.didUpdateActiveEraItem(finalValue)
            }

            let failureClosure: (Error) -> Void = { [weak self] error in
                self?.logger?.error("Did receive error: \(error)")
                self?.failPendingRequests(with: error)
            }

            eraDataProvider.addObserver(
                self,
                deliverOn: syncQueue,
                executing: updateClosure,
                failing: failureClosure,
                options: StreamableProviderObserverOptions.substrateSource()
            )

            self.eraDataProvider = eraDataProvider
        } catch {
            logger?.error("Can't make subscription")
        }
    }

    private func unsubscribe() {
        eraDataProvider?.removeObserver(self)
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
