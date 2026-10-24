import Foundation
import RobinHood
import SSFUtils
import BigInt
import SSFModels
import SSFRuntimeCodingService

final class PortionRewardCalculatorService {
    static let queueLabelPrefix = "jp.co.fearless.rewcalculator"

    private struct PendingRequest {
        let resultClosure: (Result<RewardCalculatorEngineProtocol, Error>) -> Void
        let queue: DispatchQueue?
    }

    private let syncQueue = DispatchQueue(
        label: "\(queueLabelPrefix).\(UUID().uuidString)",
        qos: .userInitiated
    )

    private var isActive: Bool = false
    /// Set by `throttle()` until the next `setup()`: nothing will answer a request then.
    private var hasStopped = false
    /// Advanced when the service starts or stops: what a load begun before reports afterwards changes nothing.
    private var loadGeneration = 0
    /// Why the validator rewards could not be read, until `setup()` reads them again: a request made meanwhile
    /// is answered with it instead of waiting for a value nothing is reading.
    private var loadFailure: Error?
    private var snapshot: BigUInt?
    private var pendingRequests: [PendingRequest] = []

    private let chainAsset: ChainAsset
    private let assetPrecision: Int16
    private let eraValidatorsService: EraValidatorServiceProtocol
    private let logger: LoggerProtocol?
    private let operationManager: OperationManagerProtocol
    private let providerFactory: SubstrateDataProviderFactoryProtocol
    private let storageFacade: StorageFacadeProtocol
    private let chainRegistry: ChainRegistryProtocol
    private let stakingDurationFactory: StakingDurationOperationFactoryProtocol
    private let storageRequestFactory: StorageRequestFactoryProtocol

    init(
        chainAsset: ChainAsset,
        assetPrecision: Int16,
        eraValidatorsService: EraValidatorServiceProtocol,
        operationManager: OperationManagerProtocol,
        providerFactory: SubstrateDataProviderFactoryProtocol,
        chainRegistry: ChainRegistryProtocol,
        stakingDurationFactory: StakingDurationOperationFactoryProtocol,
        storageFacade: StorageFacadeProtocol,
        storageRequestFactory: StorageRequestFactoryProtocol,
        logger: LoggerProtocol? = nil
    ) {
        self.chainAsset = chainAsset
        self.assetPrecision = assetPrecision
        self.storageFacade = storageFacade
        self.providerFactory = providerFactory
        self.operationManager = operationManager
        self.eraValidatorsService = eraValidatorsService
        self.stakingDurationFactory = stakingDurationFactory
        self.chainRegistry = chainRegistry
        self.storageRequestFactory = storageRequestFactory
        self.logger = logger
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

    /// Runs on `syncQueue`. The load of `generation` ended without the validator rewards: the requests waiting for
    /// them, and those made before another attempt begins, are answered with `error`.
    private func didFailLoad(_ error: Error, generation: Int) {
        logger?.error("Error on fetching total validator rewards: \(error)")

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
        guard let runtimeCodingService = chainRegistry.getRuntimeProvider(for: chainId) else {
            logger?.error(ChainRegistryError.runtimeMetadaUnavailable.localizedDescription)
            fail(request, with: ChainRegistryError.runtimeMetadaUnavailable)
            return
        }

        let durationWrapper = stakingDurationFactory.createDurationOperation(
            from: runtimeCodingService
        )

        let eraOperation = eraValidatorsService.fetchInfoOperation()

        let mapOperation = ClosureOperation<RewardCalculatorEngineProtocol> {
            let eraStakersInfo = try eraOperation.extractNoCancellableResultData()
            let stakingDuration = try durationWrapper.targetOperation.extractNoCancellableResultData()

            return PortionRewardCalculatorEngine(
                chainId: chainId,
                assetPrecision: assetPrecision,
                averageTotalRewardsPerEra: snapshot,
                validators: eraStakersInfo.validators,
                eraDurationInSeconds: stakingDuration.era
            )
        }

        mapOperation.addDependency(durationWrapper.targetOperation)
        mapOperation.addDependency(eraOperation)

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
            operations: durationWrapper.allOperations + [eraOperation, mapOperation],
            in: .transient
        )
    }

    private func notifyPendingClosures(with eraValBurned: BigUInt) {
        logger?.debug("Attempt fulfill pendings \(pendingRequests.count)")

        guard !pendingRequests.isEmpty else {
            return
        }

        let requests = pendingRequests
        pendingRequests = []

        requests.forEach {
            deliver(
                snapshot: eraValBurned,
                to: $0,
                chainId: chainAsset.chain.chainId,
                assetPrecision: assetPrecision
            )
        }

        logger?.debug("Fulfilled pendings")
    }

    private func createTotalValidatorRewardsOperation(
        dependingOn runtimeOperation: BaseOperation<RuntimeCoderFactoryProtocol>
    ) -> CompoundOperationWrapper<[StorageResponse<StringScaleMapper<BigUInt>>]> {
        guard let connection = chainRegistry.getConnection(for: chainAsset.chain.chainId) else {
            return CompoundOperationWrapper.createWithError(ChainRegistryError.connectionUnavailable)
        }

        let totalValidatorRewardsWrapper: CompoundOperationWrapper<[StorageResponse<StringScaleMapper<BigUInt>>]> =
            storageRequestFactory.queryItemsByPrefix(
                engine: connection,
                keys: { [try StorageKeyFactory().key(from: .totalValidatorReward)] },
                factory: { try runtimeOperation.extractNoCancellableResultData() },
                storagePath: .totalValidatorReward
            )

        totalValidatorRewardsWrapper.allOperations.forEach { $0.addDependency(runtimeOperation) }

        return CompoundOperationWrapper(targetOperation: totalValidatorRewardsWrapper.targetOperation, dependencies: [runtimeOperation] + totalValidatorRewardsWrapper.dependencies)
    }

    /// Runs on `syncQueue`.
    private func fetchTotalValidatorRewards(generation: Int) {
        guard let runtimeCodingService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) else {
            didFailLoad(ChainRegistryError.runtimeMetadaUnavailable, generation: generation)
            return
        }

        let runtimeOperation = runtimeCodingService.fetchCoderFactoryOperation()
        let totalValidatorRewardsOperation = createTotalValidatorRewardsOperation(dependingOn: runtimeOperation)

        totalValidatorRewardsOperation.targetOperation.completionBlock = { [weak self] in
            self?.syncQueue.async {
                guard let self, generation == self.loadGeneration else {
                    return
                }

                do {
                    let result = try totalValidatorRewardsOperation.targetOperation.extractNoCancellableResultData()

                    // Averaged over no era at all would divide by zero.
                    guard !result.isEmpty else {
                        throw ConvenienceError(error: "No total validator rewards stored")
                    }

                    let values = result.compactMap { $0.value?.value }
                    let averageTotalValidatorReward = values.reduce(BigUInt.zero, +) / BigUInt(result.count)

                    self.snapshot = averageTotalValidatorReward
                    self.loadFailure = nil
                    self.notifyPendingClosures(with: averageTotalValidatorReward)
                } catch {
                    self.didFailLoad(error, generation: generation)
                }
            }
        }

        operationManager.enqueue(operations: totalValidatorRewardsOperation.allOperations, in: .transient)
    }
}

extension PortionRewardCalculatorService: RewardCalculatorServiceProtocol {
    func setup() {
        eraValidatorsService.setup()

        syncQueue.async {
            if !self.isActive {
                self.isActive = true
                self.hasStopped = false
                self.loadGeneration += 1
            }

            // Every setup reads the rewards again, as before: requests wait for that, not for a failure kept from
            // an earlier read.
            self.loadFailure = nil
            self.fetchTotalValidatorRewards(generation: self.loadGeneration)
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
            // Stopped, it no longer answers them.
            self.failPendingRequests(with: StakingServiceError.stopped)
        }

        // setup() starts the era validators service; stopping this one stops it too.
        eraValidatorsService.throttle()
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
