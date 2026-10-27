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

    private struct Snapshot {
        let totalStake: [EraIndex: BigUInt]
        let rewardPoints: [EraIndex: EraRewardPoints]
        let validatorRewards: [EraIndex: BigUInt]
    }

    private let syncQueue = DispatchQueue(label: "jp.co.fearless.reef-rewards", qos: .userInitiated)
    private var requestId: UUID?
    private var fetchTask: Task<Void, Never>?
    private var snapshot: Result<Snapshot, Error>?
    private var isActive: Bool = false
    private var pendingRequests: [PendingRequest] = []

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

    private func fetchInfoFactory(
        runCompletionIn queue: DispatchQueue?,
        executing closure: @escaping (Result<RewardCalculatorEngineProtocol, Error>) -> Void
    ) {
        let request = PendingRequest(resultClosure: closure, queue: queue)

        if let snapshot = snapshot {
            complete(request, with: snapshot)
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

    private func complete(_ request: PendingRequest, with result: Result<Snapshot, Error>) {
        switch result {
        case let .success(snapshot):
            deliver(
                totalStake: snapshot.totalStake,
                rewardPoints: snapshot.rewardPoints,
                validatorRewards: snapshot.validatorRewards,
                to: request
            )
        case let .failure(error):
            dispatchInQueueWhenPossible(request.queue) { request.resultClosure(.failure(error)) }
        }
    }

    private func notifyPendingClosures(with result: Result<Snapshot, Error>) {
        let requests = pendingRequests
        pendingRequests = []
        requests.forEach { complete($0, with: result) }
    }

    private func acceptSnapshot(_ result: Result<Snapshot, Error>, requestId: UUID) {
        syncQueue.async {
            guard self.isActive, self.requestId == requestId else { return }
            self.snapshot = result
            self.notifyPendingClosures(with: result)
        }
    }

    private static func indexedValues<Value>(_ values: [String: Value]?) -> [EraIndex: Value] {
        (values ?? [:]).reduce(into: [:]) { result, entry in
            guard let era = EraIndex(entry.key) else { return }
            result[era] = entry.value
        }
    }

    private func fetchTotalValidatorRewards(requestId: UUID) {
        let totalStakeRequest = StakingErasTotalStakeRequest()
        let rewardPointsRequest = StakingErasRewardPointsRequest()
        let validatorRewardRequest = StakingErasValidatorRewardRequest()

        let performer = storageRequestPerformer
        let chain = chainAsset.chain
        fetchTask = Task { [weak self] in
            do {
                async let totalStake: [String: StringScaleMapper<BigUInt>]? = try await performer
                    .performPrefix(totalStakeRequest, chain: chain)
                async let rewardPoints: [String: EraRewardPoints]? = try await performer
                    .performPrefix(rewardPointsRequest, chain: chain)
                async let validatorRewards: [String: StringScaleMapper<BigUInt>]? = try await performer
                    .performPrefix(validatorRewardRequest, chain: chain)

                let totalStakeValue = try await totalStake
                let rewardPointsValue = try await rewardPoints
                let validatorRewardsValue = try await validatorRewards
                let snapshot = Snapshot(
                    totalStake: Self.indexedValues(totalStakeValue?.mapValues(\.value)),
                    rewardPoints: Self.indexedValues(rewardPointsValue),
                    validatorRewards: Self.indexedValues(validatorRewardsValue?.mapValues(\.value))
                )
                self?.acceptSnapshot(.success(snapshot), requestId: requestId)
            } catch {
                self?.logger?.error(error.localizedDescription)
                self?.acceptSnapshot(.failure(error), requestId: requestId)
            }
        }
    }
}

extension ReefRewardCalculatorService: RewardCalculatorServiceProtocol {
    func setup() {
        syncQueue.async {
            guard !self.isActive else { return }
            self.isActive = true
            if case .failure? = self.snapshot { self.snapshot = nil }
            let requestId = UUID()
            self.requestId = requestId
            self.eraValidatorsService.setup()
            self.fetchTotalValidatorRewards(requestId: requestId)
        }
    }

    func throttle() {
        syncQueue.async {
            guard self.isActive else { return }
            self.isActive = false
            self.requestId = nil
            self.fetchTask?.cancel()
            self.fetchTask = nil
            self.notifyPendingClosures(with: .failure(BaseOperationError.parentOperationCancelled))
        }
    }

    func fetchCalculatorOperation() -> BaseOperation<RewardCalculatorEngineProtocol> {
        AwaitOperation { [weak self] in
            guard let self else { throw BaseOperationError.parentOperationCancelled }
            return try await withCheckedThrowingContinuation { continuation in
                self.syncQueue.async {
                    self.fetchInfoFactory(runCompletionIn: nil) { result in
                        continuation.resume(with: result)
                    }
                }
            }
        }
    }
}
