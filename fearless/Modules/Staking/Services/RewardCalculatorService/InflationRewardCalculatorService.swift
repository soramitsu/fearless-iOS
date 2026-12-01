import Foundation
import RobinHood
import SSFUtils
import BigInt
import SSFModels

final class InflationRewardCalculatorService {
    static let queueLabelPrefix = "jp.co.fearless.rewcalculator"

    private struct PendingRequest {
        let resultClosure: (Result<RewardCalculatorEngineProtocol, Error>) -> Void
        let queue: DispatchQueue?
    }

    private let syncQueue = DispatchQueue(
        label: "\(queueLabelPrefix).\(UUID().uuidString)",
        qos: .userInitiated
    )

    private var subscriptionId: UUID?
    private var issuanceRequestId: UUID?
    private var isActive: Bool = false
    private var snapshot: Result<BigUInt, Error>?

    private var totalIssuanceDataProvider: ChainStorageProviderProtocol?
    private var pendingRequests: [PendingRequest] = []

    let chainAsset: ChainAsset
    let assetPrecision: Int16
    let eraValidatorsService: EraValidatorServiceProtocol
    let logger: LoggerProtocol?
    let operationManager: OperationManagerProtocol
    let providerFactory: SubstrateDataProviderFactoryProtocol
    let storageFacade: StorageFacadeProtocol
    let stakingDurationFactory: StakingDurationOperationFactoryProtocol
    let chainRegistry: ChainRegistryProtocol

    init(
        chainAsset: ChainAsset,
        assetPrecision: Int16,
        eraValidatorsService: EraValidatorServiceProtocol,
        operationManager: OperationManagerProtocol,
        providerFactory: SubstrateDataProviderFactoryProtocol,
        chainRegistry: ChainRegistryProtocol,
        stakingDurationFactory: StakingDurationOperationFactoryProtocol,
        storageFacade: StorageFacadeProtocol,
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
        self.logger = logger
    }

    // MARK: - Private

    private func fetchInfoFactory(
        runCompletionIn queue: DispatchQueue?,
        executing closure: @escaping (Result<RewardCalculatorEngineProtocol, Error>) -> Void
    ) {
        let request = PendingRequest(resultClosure: closure, queue: queue)

        // The snapshot and the waiting list are kept on the service's serial queue.
        syncQueue.async {
            if let snapshot = self.snapshot {
                self.deliver(
                    snapshot: snapshot,
                    to: request,
                    chainId: self.chainAsset.chain.chainId,
                    assetPrecision: self.assetPrecision
                )
            } else {
                self.pendingRequests.append(request)
            }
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

            return RewardCalculatorEngine(
                chainId: chainId,
                assetPrecision: assetPrecision,
                totalIssuance: snapshot,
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

    private func fail(_ request: PendingRequest, with error: Error) {
        dispatchInQueueWhenPossible(request.queue) {
            request.resultClosure(.failure(error))
        }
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
                to: request,
                chainId: chainAsset.chain.chainId,
                assetPrecision: assetPrecision
            )
        case let .failure(error):
            dispatchInQueueWhenPossible(request.queue) { request.resultClosure(.failure(error)) }
        }
    }

    private func notifyPendingClosures(with result: Result<BigUInt, Error>) {
        let requests = pendingRequests
        pendingRequests = []
        requests.forEach { complete($0, with: result) }
    }

    private func acceptIssuance(_ result: Result<BigUInt, Error>) {
        snapshot = result
        notifyPendingClosures(with: result)
    }

    private func notifyPendingClosures(with error: Error) {
        let requests = pendingRequests
        pendingRequests = []

        requests.forEach { fail($0, with: error) }
    }

    private func handleTotalIssuanceDecodingResult(
        result: Result<StringScaleMapper<BigUInt>, Error>?
    ) {
        switch result {
        case let .success(totalIssuance):
            acceptIssuance(.success(totalIssuance.value))
        case let .failure(error):
            logger?.error("Did receive total issuance decoding error: \(error)")
            notifyPendingClosures(with: error)
        case .none:
            logger?.warning("Error decoding operation canceled")
            notifyPendingClosures(with: BaseOperationError.parentOperationCancelled)
        }
    }

    private func didUpdateTotalIssuanceItem(_ totalIssuanceItem: ChainStorageItem?) {
        guard let runtimeCodingService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) else {
            logger?.error(ChainRegistryError.runtimeMetadaUnavailable.localizedDescription)
            notifyPendingClosures(with: ChainRegistryError.runtimeMetadaUnavailable)
            return
        }
        guard let runtimeCodingService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId)
        else {
            logger?.error(ChainRegistryError.runtimeMetadaUnavailable.localizedDescription)
            acceptIssuance(.failure(ChainRegistryError.runtimeMetadaUnavailable))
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
                guard let self, self.isActive, self.issuanceRequestId == requestId else { return }
                self.handleTotalIssuanceDecodingResult(result: decodingOperation.result)
            }
        }

        operationManager.enqueue(
            operations: [codingFactoryOperation, decodingOperation],
            in: .transient
        )
    }

    private func subscribe(subscriptionId: UUID) {
        do {
            let localKey = try LocalStorageKeyFactory().createFromStoragePath(
                .totalIssuance,
                chainId: chainAsset.chain.chainId
            )

            let totalIssuanceDataProvider = providerFactory.createStorageProvider(for: localKey)

            let updateClosure: ([DataProviderChange<ChainStorageItem>]) -> Void = { [weak self] changes in
                guard let self, self.isActive, self.subscriptionId == subscriptionId else { return }
                let finalValue: ChainStorageItem? = changes.reduce(nil) { _, item in
                    switch item {
                    case let .insert(newItem), let .update(newItem):
                        return newItem
                    case .delete:
                        return nil
                    }
                }

                self.didUpdateTotalIssuanceItem(finalValue)
            }

            let failureClosure: (Error) -> Void = { [weak self] error in
                guard let self, self.isActive, self.subscriptionId == subscriptionId else { return }
                self.issuanceRequestId = nil
                self.logger?.error("Did receive error: \(error)")
                self.acceptIssuance(.failure(error))
            }

            totalIssuanceDataProvider.addObserver(
                self,
                deliverOn: syncQueue,
                executing: updateClosure,
                failing: failureClosure
            )

            self.totalIssuanceDataProvider = totalIssuanceDataProvider
        } catch {
            logger?.error("Can't make subscription")
            acceptIssuance(.failure(error))
        }
    }

    private func unsubscribe() {
        totalIssuanceDataProvider?.removeObserver(self)
        totalIssuanceDataProvider = nil
    }
}

extension InflationRewardCalculatorService: RewardCalculatorServiceProtocol {
    func setup() {
        syncQueue.async {
            guard !self.isActive else {
                return
            }

            self.isActive = true
            if case .failure? = self.snapshot {
                self.snapshot = nil
            }
            self.eraValidatorsService.setup()
            let subscriptionId = UUID()
            self.subscriptionId = subscriptionId
            self.issuanceRequestId = nil
            self.subscribe(subscriptionId: subscriptionId)
        }
    }

    func throttle() {
        syncQueue.async {
            guard self.isActive else {
                return
            }

            self.isActive = false
            self.subscriptionId = nil
            self.issuanceRequestId = nil

            self.unsubscribe()
            self.notifyPendingClosures(with: .failure(BaseOperationError.parentOperationCancelled))
        }
    }

    func fetchCalculatorOperation() -> BaseOperation<RewardCalculatorEngineProtocol> {
        AwaitOperation { [weak self] in
            guard let self = self else { throw BaseOperationError.parentOperationCancelled }
            return try await withCheckedThrowingContinuation { continuation in
                self.fetchInfoFactory(runCompletionIn: nil) { result in
                    continuation.resume(with: result)
                }
            }
        }
    }
}
