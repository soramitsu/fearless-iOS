import Foundation
import RobinHood
import SSFUtils
import BigInt
import SSFModels

enum ParachainRewardCalculatorServiceError: Error {
    case timedOut
    case unexpectedInfo
}

final class ParachainRewardCalculatorService {
    static let queueLabelPrefix = "jp.co.fearless.rewcalculator"

    private struct PendingRequest {
        let resultClosure: (Result<RewardCalculatorEngineProtocol, Error>) -> Void
        let queue: DispatchQueue?
    }

    private let syncQueue = DispatchQueue(
        label: "\(queueLabelPrefix).\(UUID().uuidString)",
        qos: .userInitiated
    )

    private var subscriptionObserver: NSObject?
    private var isActive: Bool = false
    /// Set by `throttle()` until the next `setup()`: nothing will answer a request then.
    private var hasStopped = false
    /// Advanced by `setup()` and `throttle()`: what a load begun before reports afterwards changes nothing.
    private var loadGeneration = 0
    /// Why the total issuance could not be read, until another one arrives: a request made meanwhile is answered
    /// with it instead of waiting for a value nothing is reading.
    private var loadFailure: Error?
    private var snapshot: BigUInt?
    private var totalIssuanceDataProvider: StreamableProvider<ChainStorageItem>?
    private var pendingRequests: [PendingRequest] = []
    private let chainAsset: ChainAsset
    private let assetPrecision: Int16
    private let collatorOperationFactory: ParachainCollatorOperationFactory
    private let logger: LoggerProtocol?
    private let operationManager: OperationManagerProtocol
    private let providerFactory: SubstrateDataProviderFactoryProtocol
    private let storageFacade: StorageFacadeProtocol
    private let chainRegistry: ChainRegistryProtocol

    init(
        chainAsset: ChainAsset,
        assetPrecision: Int16,
        operationManager: OperationManagerProtocol,
        providerFactory: SubstrateDataProviderFactoryProtocol,
        chainRegistry: ChainRegistryProtocol,
        storageFacade: StorageFacadeProtocol,
        logger: LoggerProtocol? = nil,
        collatorOperationFactory: ParachainCollatorOperationFactory
    ) {
        self.chainAsset = chainAsset
        self.assetPrecision = assetPrecision
        self.storageFacade = storageFacade
        self.providerFactory = providerFactory
        self.operationManager = operationManager
        self.chainRegistry = chainRegistry
        self.logger = logger
        self.collatorOperationFactory = collatorOperationFactory
    }

    // MARK: - Private

    deinit {
        pendingRequests.forEach { fail($0, with: StakingServiceError.stopped) }
    }

    private func fail(_ request: PendingRequest, with error: Error) {
        dispatchInQueueWhenPossible(request.queue) {
            request.resultClosure(.failure(error))
        }
    }

    /// Runs on `syncQueue`. Every request still waiting for what the calculator is built from is answered
    /// with `error`.
    private func failPendingRequests(with error: Error) {
        let requests = pendingRequests
        pendingRequests = []

        requests.forEach { fail($0, with: error) }
    }

    /// Runs on `syncQueue`. The load of `generation` ended without a total issuance: the requests waiting for it,
    /// and those made before another attempt begins, are answered with `error`.
    private func didFailLoad(_ error: Error, generation: Int) {
        logger?.error("Total issuance load failed: \(error)")

        guard generation == loadGeneration, snapshot == nil else {
            return
        }

        loadFailure = error
        failPendingRequests(with: error)
    }

    /// The requests still waiting, read on `syncQueue` in order with everything else; never read it there.
    var waitingRequestCount: Int {
        syncQueue.sync { pendingRequests.count }
    }

    /// Runs on `syncQueue`, as everything that reads or changes the pending requests.
    private func fetchInfoFactory(
        runCompletionIn queue: DispatchQueue?,
        executing closure: @escaping (Result<RewardCalculatorEngineProtocol, Error>) -> Void
    ) {
        let request = PendingRequest(resultClosure: closure, queue: queue)

        if let snapshot = snapshot {
            deliver(snapshot: snapshot, to: request, chainId: chainAsset.chain.chainId, assetPrecision: assetPrecision)
        } else if hasStopped {
            fail(request, with: StakingServiceError.stopped)
        } else if let loadFailure {
            fail(request, with: loadFailure)
        } else {
            pendingRequests.append(request)
        }
    }

    private func deliver(
        snapshot: BigUInt,
        to request: PendingRequest,
        chainId: ChainModel.Id,
        assetPrecision: Int16
    ) {
        let stakedWrapper = collatorOperationFactory.staked()
        let commissionWrapper = collatorOperationFactory.commission()
        let collatorsWrapper = collatorOperationFactory.allElectedOperation()

        let mapOperation = ClosureOperation<RewardCalculatorEngineProtocol> { [weak self] in
            guard let strongSelf = self else {
                throw ParachainRewardCalculatorServiceError.unexpectedInfo
            }
            let staked = try stakedWrapper.targetOperation.extractNoCancellableResultData()
            let commission = try commissionWrapper.targetOperation.extractNoCancellableResultData()
            let collators = try collatorsWrapper.targetOperation.extractNoCancellableResultData()

            let stakedValue = BigUInt(string: staked ?? "") ?? BigUInt.zero
            let comissionValue = BigUInt(string: commission ?? "")

            let eraDurationInSeconds = TimeInterval(24 / strongSelf.chainAsset.chain.erasPerDay * 3600)

            return ParachainRewardCalculatorEngine(
                chainId: chainId,
                assetPrecision: assetPrecision,
                totalIssuance: snapshot,
                totalStaked: stakedValue,
                eraDurationInSeconds: eraDurationInSeconds,
                commission: Decimal.fromSubstratePerbill(value: comissionValue ?? BigUInt.zero) ?? Decimal.zero,
                collators: collators ?? []
            )
        }

        mapOperation.addDependency(stakedWrapper.targetOperation)
        mapOperation.addDependency(commissionWrapper.targetOperation)
        mapOperation.addDependency(collatorsWrapper.targetOperation)

        mapOperation.completionBlock = { [weak self] in
            dispatchInQueueWhenPossible(request.queue) {
                switch mapOperation.result {
                case let .success(calculator):
                    request.resultClosure(.success(calculator))
                case let .failure(error):
                    self?.logger?.error("Era stakers info fetch error: \(error)")
                    request.resultClosure(.failure(error))
                case .none:
                    self?.logger?.warning("Era stakers info fetch cancelled")
                    request.resultClosure(.failure(BaseOperationError.parentOperationCancelled))
                }
            }
        }

        operationManager.enqueue(
            operations: stakedWrapper.allOperations + commissionWrapper.allOperations + collatorsWrapper.allOperations + [mapOperation],
            in: .transient
        )
    }

    private func notifyPendingClosures(with totalIssuance: BigUInt) {
        logger?.debug("Attempt fulfill pendings \(pendingRequests.count)")

        guard !pendingRequests.isEmpty else {
            return
        }

        let requests = pendingRequests
        pendingRequests = []

        requests.forEach {
            deliver(
                snapshot: totalIssuance,
                to: $0,
                chainId: chainAsset.chain.chainId,
                assetPrecision: assetPrecision
            )
        }

        logger?.debug("Fulfilled pendings")
    }

    private func handleTotalIssuanceDecodingResult(
        result: Result<StringScaleMapper<BigUInt>, Error>?,
        generation: Int
    ) {
        guard generation == loadGeneration else {
            return
        }

        switch result {
        case let .success(totalIssuance):
            snapshot = totalIssuance.value
            loadFailure = nil
            notifyPendingClosures(with: totalIssuance.value)
        case let .failure(error):
            didFailLoad(error, generation: generation)
        case .none:
            didFailLoad(BaseOperationError.parentOperationCancelled, generation: generation)
        }
    }

    private func didUpdateTotalIssuanceItem(_ totalIssuanceItem: ChainStorageItem?, generation: Int) {
        // Nothing stored yet: nothing to decode, and requests wait for it.
        guard let totalIssuanceItem = totalIssuanceItem else {
            return
        }

        guard let runtimeCodingService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) else {
            didFailLoad(ChainRegistryError.runtimeMetadaUnavailable, generation: generation)
            return
        }

        let codingFactoryOperation = runtimeCodingService.fetchCoderFactoryOperation()
        let decodingOperation =
            StorageDecodingOperation<StringScaleMapper<BigUInt>>(
                path: .totalIssuance,
                data: totalIssuanceItem.data
            )
        decodingOperation.configurationBlock = {
            do {
                decodingOperation.codingFactory = try codingFactoryOperation
                    .extractNoCancellableResultData()
            } catch {
                decodingOperation.result = .failure(error)
            }
        }

        decodingOperation.addDependency(codingFactoryOperation)

        decodingOperation.completionBlock = { [weak self] in
            self?.syncQueue.async {
                self?.handleTotalIssuanceDecodingResult(result: decodingOperation.result, generation: generation)
            }
        }

        operationManager.enqueue(
            operations: [codingFactoryOperation, decodingOperation],
            in: .transient
        )
    }

    private func subscribe() {
        let observer = NSObject()
        subscriptionObserver = observer

        do {
            let localKey = try LocalStorageKeyFactory().createFromStoragePath(
                .totalIssuance,
                chainId: chainAsset.chain.chainId
            )

            let totalIssuanceDataProvider = providerFactory.createStorageProvider(for: localKey)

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

                // Another total issuance is another attempt: requests wait for it again.
                guard finalValue != nil else { return }
                self.loadGeneration += 1
                self.loadFailure = nil
                self.didUpdateTotalIssuanceItem(finalValue, generation: self.loadGeneration)
            }

            let failureClosure: (Error) -> Void = { [weak self] error in
                guard let self, self.subscriptionObserver === observer else { return }
                self.loadGeneration += 1
                self.didFailLoad(error, generation: self.loadGeneration)
            }

            totalIssuanceDataProvider.addObserver(
                observer,
                deliverOn: syncQueue,
                executing: updateClosure,
                failing: failureClosure,
                options: StreamableProviderObserverOptions.substrateSource()
            )

            self.totalIssuanceDataProvider = totalIssuanceDataProvider
        } catch {
            didFailLoad(error, generation: loadGeneration)
        }
    }

    private func unsubscribe() {
        if let observer = subscriptionObserver {
            totalIssuanceDataProvider?.removeObserver(observer)
        }
        subscriptionObserver = nil
        totalIssuanceDataProvider = nil
    }
}

extension ParachainRewardCalculatorService: RewardCalculatorServiceProtocol {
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
            // Stopped, it never receives the total issuance these requests wait for.
            self.failPendingRequests(with: StakingServiceError.stopped)
        }
    }

    func fetchCalculatorOperation() -> BaseOperation<RewardCalculatorEngineProtocol> {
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
