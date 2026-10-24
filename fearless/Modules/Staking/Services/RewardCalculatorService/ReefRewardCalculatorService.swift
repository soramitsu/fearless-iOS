import Foundation
import RobinHood
import SSFUtils
import BigInt
import SSFModels
import SSFStorageQueryKit

final class ReefRewardCalculatorService {
    private struct PendingRequest {
        let resultClosure: (Result<RewardCalculatorEngineProtocol, Error>) -> Void
        let queue: DispatchQueue?
    }

    private let syncQueue = DispatchQueue(
        label: "jp.co.fearless.rewcalculator.reef.\(UUID().uuidString)",
        qos: .userInitiated
    )

    private var isActive: Bool = false
    /// Set by `throttle()` until the next `setup()`: nothing will answer a request then.
    private var hasStopped = false
    /// Advanced when the service starts or stops: what a load begun before reports afterwards changes nothing.
    private var loadGeneration = 0
    /// Why the era tables could not be read, until `setup()` reads them again: a request made meanwhile is
    /// answered with it instead of waiting for tables nothing is reading.
    private var loadFailure: Error?
    private var pendingRequests: [PendingRequest] = []
    private var totalStakeByEra: [EraIndex: BigUInt]?
    private var rewardPointsByEra: [EraIndex: EraRewardPoints]?
    private var validatorRewardsByEra: [EraIndex: BigUInt]?

    private let chainAsset: ChainAsset
    private let eraValidatorsService: EraValidatorServiceProtocol
    private let logger: LoggerProtocol?
    private let operationManager: OperationManagerProtocol
    private let chainRegistry: ChainRegistryProtocol
    private let storageRequestPerformer: SSFStorageQueryKit.StorageRequestPerformer

    init(
        chainAsset: ChainAsset,
        eraValidatorsService: EraValidatorServiceProtocol,
        operationManager: OperationManagerProtocol,
        chainRegistry: ChainRegistryProtocol,
        logger: LoggerProtocol? = nil,
        storageRequestPerformer: SSFStorageQueryKit.StorageRequestPerformer
    ) {
        self.chainAsset = chainAsset
        self.operationManager = operationManager
        self.eraValidatorsService = eraValidatorsService
        self.chainRegistry = chainRegistry
        self.storageRequestPerformer = storageRequestPerformer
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

    /// Runs on `syncQueue`. The load of `generation` ended without the era tables: the requests waiting for them,
    /// and those made before another attempt begins, are answered with `error`.
    private func didFailLoad(_ error: Error, generation: Int) {
        logger?.error(error.localizedDescription)

        guard generation == loadGeneration, totalStakeByEra == nil else {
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

        if
            let totalStakeByEra = totalStakeByEra,
            let rewardPointsByEra = rewardPointsByEra,
            let validatorRewardsByEra = validatorRewardsByEra {
            deliver(
                totalStake: totalStakeByEra,
                rewardPoints: rewardPointsByEra,
                validatorRewards: validatorRewardsByEra,
                to: request
            )
        } else if hasStopped {
            fail(request, with: StakingServiceError.stopped)
        } else if let loadFailure {
            fail(request, with: loadFailure)
        } else {
            pendingRequests.append(request)
        }
    }

    private func deliver(
        totalStake: [EraIndex: BigUInt],
        rewardPoints: [EraIndex: EraRewardPoints],
        validatorRewards: [EraIndex: BigUInt],
        to request: PendingRequest
    ) {
        let eraOperation = eraValidatorsService.fetchInfoOperation()

        let mapOperation = ClosureOperation<RewardCalculatorEngineProtocol> { [weak self] in
            guard let self else {
                throw ConvenienceError(error: "Service corrupted")
            }

            let eraStakersInfo = try eraOperation.extractNoCancellableResultData()

            return ReefRewardCalculatorEngine(
                totalStakeByEra: totalStake,
                rewardPointsByEra: rewardPoints,
                validatorRewardsByEra: validatorRewards,
                validators: eraStakersInfo.validators,
                chainAsset: self.chainAsset
            )
        }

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
            operations: [eraOperation, mapOperation],
            in: .transient
        )
    }

    private func notifyPendingClosures(
        with totalStake: [EraIndex: BigUInt],
        rewardPoints: [EraIndex: EraRewardPoints],
        validatorRewards: [EraIndex: BigUInt]
    ) {
        guard pendingRequests.isNotEmpty else {
            return
        }

        let requests = pendingRequests
        pendingRequests = []

        requests.forEach {
            deliver(
                totalStake: totalStake,
                rewardPoints: rewardPoints,
                validatorRewards: validatorRewards,
                to: $0
            )
        }
    }

    private func fetchTotalValidatorRewards(generation: Int) {
        let totalStakeRequest = StakingErasTotalStakeRequest()
        let rewardPointsRequest = StakingErasRewardPointsRequest()
        let validatorRewardRequest = StakingErasValidatorRewardRequest()

        Task {
            do {
                async let totalStake: [String: StringScaleMapper<BigUInt>]? = try await storageRequestPerformer.performPrefix(totalStakeRequest, chain: chainAsset.chain)
                async let rewardPoints: [String: EraRewardPoints]? = try await storageRequestPerformer.performPrefix(rewardPointsRequest, chain: chainAsset.chain)
                async let validatorRewards: [String: StringScaleMapper<BigUInt>]? = try await storageRequestPerformer.performPrefix(validatorRewardRequest, chain: chainAsset.chain)

                let totalStakeValue = try await totalStake
                let totalStakeByEra = totalStakeValue?.keys.reduce([EraIndex: BigUInt]()) { partialResult, key in
                    var map = partialResult

                    guard let era = EraIndex(key), let value = totalStakeValue?[key]?.value else {
                        return partialResult
                    }

                    map[era] = value

                    return map
                }

                let rewardPointsValue = try await rewardPoints
                let rewardPointsByEra = rewardPointsValue?.keys.reduce([EraIndex: EraRewardPoints]()) { partialResult, key in
                    var map = partialResult

                    guard let era = EraIndex(key), let points = rewardPointsValue?[key] else {
                        return partialResult
                    }

                    map[era] = points

                    return map
                }

                let validatorRewardsValue = try await validatorRewards
                let validatorRewardsByEra = validatorRewardsValue?.keys.reduce([EraIndex: BigUInt]()) { partialResult, key in
                    var map = partialResult

                    guard let era = EraIndex(key), let value = validatorRewardsValue?[key]?.value else {
                        return partialResult
                    }

                    map[era] = value

                    return map
                }

                syncQueue.async {
                    guard generation == self.loadGeneration else {
                        return
                    }

                    // Stored, so that a later request is answered at once instead of waiting for good.
                    self.loadFailure = nil
                    self.totalStakeByEra = totalStakeByEra.or([:])
                    self.rewardPointsByEra = rewardPointsByEra.or([:])
                    self.validatorRewardsByEra = validatorRewardsByEra.or([:])

                    self.notifyPendingClosures(
                        with: totalStakeByEra.or([:]),
                        rewardPoints: rewardPointsByEra.or([:]),
                        validatorRewards: validatorRewardsByEra.or([:])
                    )
                }
            } catch {
                syncQueue.async {
                    self.didFailLoad(error, generation: generation)
                }
            }
        }
    }
}

extension ReefRewardCalculatorService: RewardCalculatorServiceProtocol {
    func setup() {
        eraValidatorsService.setup()

        syncQueue.async {
            if !self.isActive {
                self.isActive = true
                self.hasStopped = false
                self.loadGeneration += 1
            }

            // Every setup reads the tables again, as before: requests wait for that, not for a failure kept from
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
