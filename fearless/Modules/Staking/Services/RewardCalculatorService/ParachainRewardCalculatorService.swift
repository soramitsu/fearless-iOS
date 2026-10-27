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

    private var subscriptionId: UUID?
    private var issuanceRequestId: UUID?
    private var isActive: Bool = false
    private var snapshot: Result<BigUInt, Error>?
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
                commission: Decimal.fromSubstratePerbill(value: comissionValue ?? BigUInt.zero) ?? Decimal
                    .zero,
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
            operations: stakedWrapper.allOperations + commissionWrapper.allOperations + collatorsWrapper
                .allOperations + [mapOperation],
            in: .transient
        )
    }

    private func complete(_ request: PendingRequest, with result: Result<BigUInt, Error>) {
        switch result {
        case let .success(totalIssuance):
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

    private func handleTotalIssuanceDecodingResult(
        result: Result<StringScaleMapper<BigUInt>, Error>?
    ) {
        switch result {
        case let .success(totalIssuance):
            acceptIssuance(.success(totalIssuance.value))
        case let .failure(error):
            logger?.error("Did receive total issuance decoding error: \(error)")
            acceptIssuance(.failure(error))
        case .none:
            logger?.warning("Error decoding operation canceled")
            acceptIssuance(.failure(BaseOperationError.parentOperationCancelled))
        }
    }

    private func didUpdateTotalIssuanceItem(_ totalIssuanceItem: ChainStorageItem?) {
        let requestId = UUID()
        issuanceRequestId = requestId
        guard let totalIssuanceItem = totalIssuanceItem else {
            snapshot = nil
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
                failing: failureClosure,
                options: StreamableProviderObserverOptions.substrateSource()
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

extension ParachainRewardCalculatorService: RewardCalculatorServiceProtocol {
    func setup() {
        syncQueue.async {
            guard !self.isActive else {
                return
            }

            self.isActive = true
            if case .failure? = self.snapshot { self.snapshot = nil }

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
