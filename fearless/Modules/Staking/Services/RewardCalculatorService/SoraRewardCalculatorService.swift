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
    private var isActive = false
    private var requestId: UUID?
    private var snapshot: Result<Snapshot, Error>?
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

    private func isCurrent(_ requestId: UUID) -> Bool {
        isActive && self.requestId == requestId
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
        guard !settings.availableDexIds.isEmpty else {
            accept(.failure(PipelineError.missingDex), requestId: requestId)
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
        let map = createRateOperation(quotes: quotes, precision: rewardPrecision)
        quotes.forEach { map.addDependency($0) }
        map.completionBlock = { [weak self] in
            self?.syncQueue.async { [weak self] in
                guard let self, self.isCurrent(requestId) else { return }
                do {
                    let rate = try map.extractNoCancellableResultData()
                    self.fetchTotalValidatorRewards(
                        rate: rate,
                        precision: rewardPrecision,
                        requestId: requestId
                    )
                } catch {
                    self.accept(.failure(error), requestId: requestId)
                }
            }
        }
        operationManager.enqueue(operations: quotes + [map], in: .transient)
    }

    func createRateOperation(
        quotes: [JSONRPCOperation<[PolkaswapJSON], SwapValues>], precision: Int16
    ) -> ClosureOperation<Decimal> {
        ClosureOperation<Decimal> {
            var errors: [Error] = []
            let amounts = quotes.compactMap { operation -> BigUInt? in
                do {
                    let result = try operation.extractNoCancellableResultData()
                    guard let amount = BigUInt(string: result.amount), amount > 0 else { return nil }
                    return amount
                } catch {
                    errors.append(error)
                    return nil
                }
            }
            guard let received = amounts.max(),
                  let rate = Decimal.fromSubstrateAmount(received, precision: precision),
                  rate > 0 else {
                throw errors.first ?? PipelineError.invalidQuote
            }
            // The quote input is exactly one staking token, so its output is the conversion rate.
            return rate
        }
    }

    func fetchTotalValidatorRewards(rate: Decimal, precision: Int16, requestId: UUID) {
        let performer = storageRequestPerformer
        let chain = chainAsset.chain
        fetchTask = Task { [weak self] in
            do {
                async let totalStake: [String: StringScaleMapper<BigUInt>]? = performer
                    .performPrefix(StakingErasTotalStakeRequest(), chain: chain)
                async let rewardPoints: [String: EraRewardPoints]? = performer
                    .performPrefix(StakingErasRewardPointsRequest(), chain: chain)
                async let rewards: [String: StringScaleMapper<BigUInt>]? = performer
                    .performPrefix(StakingErasValidatorRewardRequest(), chain: chain)
                let stakeValues = try await totalStake
                let pointValues = try await rewardPoints
                let rewardValues = try await rewards
                let snapshot = Snapshot(
                    totalStake: Self.eraMap(stakeValues).mapValues(\.value),
                    rewardPoints: Self.eraMap(pointValues),
                    validatorRewards: Self.eraMap(rewardValues).mapValues(\.value),
                    rewardAssetRate: rate,
                    rewardPrecision: precision
                )
                self?.syncQueue
                    .async { [weak self] in self?.accept(.success(snapshot), requestId: requestId) }
            } catch {
                self?.syncQueue.async { [weak self] in self?.accept(.failure(error), requestId: requestId) }
            }
        }
    }

    static func eraMap<Value>(_ entries: [String: Value]?) -> [EraIndex: Value] {
        (entries ?? [:]).reduce(into: [:]) { result, item in
            if let era = EraIndex(item.key) { result[era] = item.value }
        }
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
                    self.fetchInfoFactory { continuation.resume(with: $0) }
                }
            }
        }
    }
}
