import Foundation
import RobinHood
import SSFUtils
import BigInt
import SSFModels
import SSFStorageQueryKit

final class SoraRewardCalculatorService {
    static let queueLabelPrefix = "jp.co.fearless.rewcalculator"

    private enum PipelineError: Error {
        case missingRewardAsset
        case missingSettings
        case missingDex
        case invalidQuote
    }

    private struct PendingRequest {
        let resultClosure: (Result<RewardCalculatorEngineProtocol, Error>) -> Void
        let queue: DispatchQueue?
    }

    private struct Snapshot {
        let totalStake: [EraIndex: BigUInt]
        let rewardPoints: [EraIndex: EraRewardPoints]
        let validatorRewards: [EraIndex: BigUInt]
        let rewardAssetRate: Decimal
        let rewardPrecision: Int16
    }

    private let syncQueue = DispatchQueue(
        label: "\(queueLabelPrefix).\(UUID().uuidString)",
        qos: .userInitiated
    )

    private var isActive: Bool = false
    private var snapshot: BigUInt?
    private var rewardChainAsset: ChainAsset?
    private var polkaswapRemoteSettings: PolkaswapRemoteSettings?
    private var dexIds: [UInt32] = []
    private var marketSource: SwapMarketSourceProtocol?
    private var totalStakeByEra: [EraIndex: BigUInt]?
    private var rewardPointsByEra: [EraIndex: EraRewardPoints]?
    private var validatorRewardsByEra: [EraIndex: BigUInt]?
    private var historyError: Error?

    private var swapValues: [SwapValues] = []
    private var swapValueErrors: [Error] = []
    private var dexInfos: [PolkaswapDexInfo] = []
    private var rewardAssetRate: Decimal?

    private var pendingRequests: [PendingRequest] = []
    private var fetchTask: Task<Void, Never>?

    private let chainAsset: ChainAsset
    private let eraValidatorsService: EraValidatorServiceProtocol
    private let logger: LoggerProtocol?
    private let operationManager: OperationManagerProtocol
    private let chainRegistry: ChainRegistryProtocol
    private let stakingDurationFactory: StakingDurationOperationFactoryProtocol
    private let polkaswapOperationFactory: PolkaswapOperationFactoryProtocol
    private let chainAssetFetching: ChainAssetFetchingProtocol
    private let settingsRepository: AnyDataProviderRepository<PolkaswapRemoteSettings>
    private let storageRequestPerformer: SSFStorageQueryKit.StorageRequestPerformer

    init(
        chainAsset: ChainAsset,
        assetPrecision _: Int16,
        eraValidatorsService: EraValidatorServiceProtocol,
        operationManager: OperationManagerProtocol,
        providerFactory _: SubstrateDataProviderFactoryProtocol,
        chainRegistry: ChainRegistryProtocol,
        stakingDurationFactory: StakingDurationOperationFactoryProtocol,
        storageFacade _: StorageFacadeProtocol,
        polkaswapOperationFactory: PolkaswapOperationFactoryProtocol,
        chainAssetFetching: ChainAssetFetchingProtocol,
        settingsRepository: AnyDataProviderRepository<PolkaswapRemoteSettings>,
        logger: LoggerProtocol? = nil,
        storageRequestFactory _: StorageRequestFactoryProtocol,
        storageRequestPerformer: SSFStorageQueryKit.StorageRequestPerformer
    ) {
        self.chainAsset = chainAsset
        self.eraValidatorsService = eraValidatorsService
        self.operationManager = operationManager
        self.chainRegistry = chainRegistry
        self.stakingDurationFactory = stakingDurationFactory
        self.polkaswapOperationFactory = polkaswapOperationFactory
        self.chainAssetFetching = chainAssetFetching
        self.settingsRepository = settingsRepository
        self.logger = logger
        self.storageRequestPerformer = storageRequestPerformer
    }

    // MARK: - Polkaswap quoutes

    private func fetchQuotes() {
        guard let swapToChainAsset = rewardChainAsset,
              let marketSourcer = marketSource,
              let swapFromAssetId = chainAsset.asset.currencyId,
              let swapToAssetId = swapToChainAsset.asset.currencyId
        else {
            return
        }

        let amount: BigUInt = 1_000_000_000_000_000_000
        let amountString = String(amount)

        let quoteParams = PolkaswapQuoteParams(
            fromAssetId: swapFromAssetId,
            toAssetId: swapToAssetId,
            amount: amountString,
            swapVariant: .desiredInput,
            liquiditySources: marketSourcer.getRemoteMarketSources(),
            filterMode: LiquiditySourceType.smart.filterMode
        )

        syncQueue.sync {
            swapValues.removeAll()
            swapValueErrors.removeAll()
            dexInfos.removeAll()
        }
        var allOperations: [Operation] = []
        let group = DispatchGroup()

        dexIds.forEach { dexId in
            group.enter()
            let quotesOperation = polkaswapOperationFactory
                .createPolkaswapQuoteOperation(dexId: dexId, params: quoteParams)

            quotesOperation.completionBlock = { [weak self, dexId, group] in
                guard let strongSelf = self else { return }
                // Answers complete concurrently; a barrier on a global queue serialised nothing.
                strongSelf.syncQueue.sync {
                    do {
                        var result = try quotesOperation.extractNoCancellableResultData()
                        result.dexId = dexId
                        strongSelf.swapValues.append(result)
                    } catch {
                        strongSelf.swapValueErrors.append(error)
                    }
                }
                group.leave()
            }
            allOperations.append(quotesOperation)
        }
        operationManager.enqueue(operations: allOperations, in: .blockAfter)

        let workItem = DispatchWorkItem { [weak self] in
            let rewardAssetAmount = self?.swapValues.compactMap { BigUInt(string: $0.amount) }.max()
            guard
                let rewardAssetAmount = rewardAssetAmount,
                let rewardChainAsset = self?.rewardChainAsset,
                let stakingChainAsset = self?.chainAsset,
                let stakingAmountDecimal = Decimal.fromSubstrateAmount(amount, precision: Int16(stakingChainAsset.asset.precision)),
                let receivedAmountDecimal = Decimal.fromSubstrateAmount(rewardAssetAmount, precision: Int16(rewardChainAsset.asset.precision))
            else {
                return
            }

            self?.rewardAssetRate = receivedAmountDecimal / stakingAmountDecimal

            self?.fetchTotalValidatorRewards()
        }

        group.notify(queue: syncQueue, work: workItem)
    }

    private func accept(_ result: Result<Snapshot, Error>, requestId: UUID) {
        guard isCurrent(requestId) else { return }
        snapshot = result
        fetchTask = nil
        notifyPendingClosures(with: result)
    }

    private func notifyPendingClosures(with result: Result<Snapshot, Error>) {
        let requests = pendingRequests
        pendingRequests = []
        requests.forEach { complete($0, with: result) }
    }

    private func fetchInfoFactory(
        executing closure: @escaping (Result<RewardCalculatorEngineProtocol, Error>)
            -> Void
    ) {
        let request = PendingRequest(resultClosure: closure, queue: nil)
        if let snapshot { complete(request, with: snapshot) } else { pendingRequests.append(request) }
    }

    private func complete(_ request: PendingRequest, with result: Result<Snapshot, Error>) {
        switch result {
        case let .success(snapshot):
            deliver(snapshot, to: request)
        case let .failure(error):
            logger?.error(error.localizedDescription)
            dispatchInQueueWhenPossible(request.queue) { request.resultClosure(.failure(error)) }
        }
    }

    private func deliver(_ snapshot: Snapshot, to request: PendingRequest) {
        guard let runtime = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) else {
            dispatchInQueueWhenPossible(request.queue) {
                request.resultClosure(.failure(ChainRegistryError.runtimeMetadaUnavailable))
            }
            return
        }
        let duration = stakingDurationFactory.createDurationOperation(from: runtime)
        let era = eraValidatorsService.fetchInfoOperation()
        let chainAsset = chainAsset
        let map = ClosureOperation<RewardCalculatorEngineProtocol> {
            let validators = try era.extractNoCancellableResultData().validators
            let period = try duration.targetOperation.extractNoCancellableResultData()
            return SoraRewardCalculatorEngine(
                totalStakeByEra: snapshot.totalStake,
                rewardPointsByEra: snapshot.rewardPoints,
                validatorRewardsByEra: snapshot.validatorRewards,
                validators: validators,
                chainAsset: chainAsset,
                eraDurationInSeconds: period.era,
                rewardAssetRate: snapshot.rewardAssetRate,
                rewardAssetPrecision: snapshot.rewardPrecision
            )
        }
        map.addDependency(duration.targetOperation)
        map.addDependency(era)
        map.completionBlock = {
            dispatchInQueueWhenPossible(request.queue) {
                request.resultClosure(map.result ?? .failure(BaseOperationError.parentOperationCancelled))
            }
        }
        operationManager.enqueue(operations: duration.allOperations + [era, map], in: .transient)
    }
}

private extension SoraRewardCalculatorService {
    func fetchRewardChainAsset(requestId: UUID) {
        guard let name = chainAsset.chain.stakingSettings?.rewardAssetName else {
            accept(.failure(PipelineError.missingRewardAsset), requestId: requestId)
            return
        }
        chainAssetFetching.fetch(
            shouldUseCache: true,
            filters: [.assetName(name), .chainId(chainAsset.chain.chainId)],
            sortDescriptors: []
        ) { [weak self] result in
            self?.syncQueue.async { [weak self] in
                guard let self, self.isCurrent(requestId) else { return }
                do {
                    guard let assets = try result?.get(),
                          let reward = assets
                          .first(where: { $0.asset.symbol.lowercased() == name.lowercased() }) else {
                        throw PipelineError.missingRewardAsset
                    }
                    self.fetchPolkaswapSettings(rewardAsset: reward, requestId: requestId)
                } catch {
                    self.accept(.failure(error), requestId: requestId)
                }
            }
        }
    }

    func fetchPolkaswapSettings(rewardAsset: ChainAsset, requestId: UUID) {
        let operation = settingsRepository.fetchAllOperation(with: RepositoryFetchOptions())
        operation.completionBlock = { [weak self] in
            self?.syncQueue.async { [weak self] in
                guard let self, self.isCurrent(requestId) else { return }
                do {
                    guard let settings = try operation.extractNoCancellableResultData().first else {
                        throw PipelineError.missingSettings
                    }
                    self.fetchQuotes(settings: settings, rewardAsset: rewardAsset, requestId: requestId)
                } catch {
                    self.accept(.failure(error), requestId: requestId)
                }
            }
        }
        operationManager.enqueue(operations: [operation], in: .transient)
    }

    func fetchQuotes(settings: PolkaswapRemoteSettings, rewardAsset: ChainAsset, requestId: UUID) {
        guard let from = chainAsset.asset.currencyId, let target = rewardAsset.asset.currencyId,
              let rewardPrecision = Int16(exactly: rewardAsset.asset.precision) else {
            accept(.failure(PipelineError.missingRewardAsset), requestId: requestId)
            return
        }

        chainAssetFetching.fetch(
            shouldUseCache: true,
            filters: [.assetName(assetName), .chainId(chainAsset.chain.chainId)],
            sortDescriptors: []
        ) { [weak self] result in
            switch result {
            case let .success(chainAssets):
                let rewardChainAsset = chainAssets.first(where: { $0.asset.symbol.lowercased() == assetName.lowercased() })
                self?.rewardChainAsset = rewardChainAsset

                self?.fetchPolkaswapSettings()
            case let .failure(error):
                self?.logger?.error(error.localizedDescription)
            case .none:
                break
            }
        }
    }

    // MARK: - Private

    private func fetchInfoFactory(
        runCompletionIn queue: DispatchQueue?,
        executing closure: @escaping (Result<RewardCalculatorEngineProtocol, Error>) -> Void
    ) {
        let request = PendingRequest(resultClosure: closure, queue: queue)

        syncQueue.async {
            if let stake = self.totalStakeByEra,
               let points = self.rewardPointsByEra,
               let rewards = self.validatorRewardsByEra {
                self.deliver(totalStake: stake, rewardPoints: points, validatorRewards: rewards, to: request)
            } else if let historyError = self.historyError {
                self.fail(request, with: historyError)
            } else {
                self.pendingRequests.append(request)
            }
        }
    }

    private func deliver(
        totalStake: [EraIndex: BigUInt],
        rewardPoints: [EraIndex: EraRewardPoints],
        validatorRewards: [EraIndex: BigUInt],
        to request: PendingRequest
    ) {
        guard let runtimeCodingService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) else {
            logger?.error(ChainRegistryError.runtimeMetadaUnavailable.localizedDescription)
            fail(request, with: ChainRegistryError.runtimeMetadaUnavailable)
            return
        }
        guard let market = SwapMarketSource(fromAssetId: from, toAssetId: target, remoteSettings: settings) else {
            accept(.failure(PipelineError.missingRewardAsset), requestId: requestId)
            return
        }
        market.didLoad([.smart])
        let amount = BigUInt(10).power(Int(chainAsset.asset.precision))
        let params = PolkaswapQuoteParams(
            fromAssetId: from, toAssetId: target, amount: String(amount), swapVariant: .desiredInput,
            liquiditySources: market.getRemoteMarketSources(),
            filterMode: LiquiditySourceType.smart.filterMode
        )
        let quotes = settings.availableDexIds.map {
            polkaswapOperationFactory.createPolkaswapQuoteOperation(dexId: $0.code, params: params)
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
        operationManager.enqueue(operations: quotes + [map], in: .transient)
    }

    private func fail(_ request: PendingRequest, with error: Error) {
        dispatchInQueueWhenPossible(request.queue) {
            request.resultClosure(.failure(error))
        }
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

    private func fetchTotalValidatorRewards() {
        syncQueue.async {
            self.historyError = nil
        }

        Task {
            do {
                let history = try await SoraEraRewardHistory.fetch(storageRequestPerformer, chain: chainAsset.chain)
                syncQueue.async {
                    self.storeHistory(history)
                }
            } catch {
                logger?.error(error.localizedDescription)
                syncQueue.async {
                    self.failHistory(error)
                }
            }
        }
    }

    /// Keeps the history so requests made later are answered too; only the requests already waiting used to be.
    private func storeHistory(_ history: SoraEraRewardHistory) {
        totalStakeByEra = history.totalStakeByEra
        rewardPointsByEra = history.rewardPointsByEra
        validatorRewardsByEra = history.validatorRewardsByEra
        historyError = nil
        notifyPendingClosures(
            with: history.totalStakeByEra,
            rewardPoints: history.rewardPointsByEra,
            validatorRewards: history.validatorRewardsByEra
        )
    }

    /// Waiting and later requests learn that the history could not be read instead of waiting forever.
    private func failHistory(_ error: Error) {
        historyError = error
        let requests = pendingRequests
        pendingRequests = []
        requests.forEach { fail($0, with: error) }
    }
}

extension SoraRewardCalculatorService: RewardCalculatorServiceProtocol {
    func setup() {
        syncQueue.async {
            guard !self.isActive else { return }
            self.isActive = true
            if case .failure? = self.snapshot { self.snapshot = nil }
            let requestId = UUID()
            self.requestId = requestId
            self.eraValidatorsService.setup()
            self.fetchRewardChainAsset(requestId: requestId)
        }
    }

    func throttle() {
        syncQueue.async {
            guard self.isActive else {
                return
            }

            self.isActive = false
            self.requestId = nil
            self.fetchTask?.cancel()
            self.fetchTask = nil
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
