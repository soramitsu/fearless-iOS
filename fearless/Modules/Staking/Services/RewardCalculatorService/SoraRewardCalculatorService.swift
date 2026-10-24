import Foundation
import RobinHood
import SSFUtils
import BigInt
import SSFModels
import SSFStorageQueryKit

enum SoraRewardCalculatorServiceError: Error {
    /// The network names no reward asset, or the catalog has none by that name.
    case missingRewardAsset
    /// No Polkaswap settings are stored to quote the reward asset with.
    case missingPolkaswapSettings
    /// No Polkaswap quote converts the staked asset into the reward asset.
    case missingQuote
}

final class SoraRewardCalculatorService {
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
    /// Why the reward asset, its quote or the era tables could not be read, until `setup()` reads them again: a
    /// request made meanwhile is answered with it instead of waiting for tables nothing is reading.
    private var loadFailure: Error?
    private var snapshot: BigUInt?
    private var rewardChainAsset: ChainAsset?
    private var polkaswapRemoteSettings: PolkaswapRemoteSettings?
    private var dexIds: [UInt32] = []
    private var marketSource: SwapMarketSourceProtocol?
    private var totalStakeByEra: [EraIndex: BigUInt]?
    private var rewardPointsByEra: [EraIndex: EraRewardPoints]?
    private var validatorRewardsByEra: [EraIndex: BigUInt]?

    private var swapValues: [SwapValues] = []
    private var swapValueErrors: [Error] = []
    private var dexInfos: [PolkaswapDexInfo] = []
    private var rewardAssetRate: Decimal?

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
    private let polkaswapOperationFactory: PolkaswapOperationFactoryProtocol
    private let chainAssetFetching: ChainAssetFetchingProtocol
    private let settingsRepository: AnyDataProviderRepository<PolkaswapRemoteSettings>
    private let storageRequestFactory: StorageRequestFactoryProtocol
    private let storageRequestPerformer: SSFStorageQueryKit.StorageRequestPerformer

    init(
        chainAsset: ChainAsset,
        assetPrecision: Int16,
        eraValidatorsService: EraValidatorServiceProtocol,
        operationManager: OperationManagerProtocol,
        providerFactory: SubstrateDataProviderFactoryProtocol,
        chainRegistry: ChainRegistryProtocol,
        stakingDurationFactory: StakingDurationOperationFactoryProtocol,
        storageFacade: StorageFacadeProtocol,
        polkaswapOperationFactory: PolkaswapOperationFactoryProtocol,
        chainAssetFetching: ChainAssetFetchingProtocol,
        settingsRepository: AnyDataProviderRepository<PolkaswapRemoteSettings>,
        logger: LoggerProtocol? = nil,
        storageRequestFactory: StorageRequestFactoryProtocol,
        storageRequestPerformer: SSFStorageQueryKit.StorageRequestPerformer
    ) {
        self.chainAsset = chainAsset
        self.assetPrecision = assetPrecision
        self.storageFacade = storageFacade
        self.providerFactory = providerFactory
        self.operationManager = operationManager
        self.eraValidatorsService = eraValidatorsService
        self.stakingDurationFactory = stakingDurationFactory
        self.chainRegistry = chainRegistry
        self.polkaswapOperationFactory = polkaswapOperationFactory
        self.chainAssetFetching = chainAssetFetching
        self.settingsRepository = settingsRepository
        self.logger = logger
        self.storageRequestFactory = storageRequestFactory
        self.storageRequestPerformer = storageRequestPerformer
    }

    // MARK: - Polkaswap quoutes

    private func fetchQuotes(generation: Int) {
        guard let swapToChainAsset = rewardChainAsset,
              let marketSourcer = marketSource,
              let swapFromAssetId = chainAsset.asset.currencyId,
              let swapToAssetId = swapToChainAsset.asset.currencyId
        else {
            failLoad(SoraRewardCalculatorServiceError.missingQuote, generation: generation)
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

        swapValues.removeAll()
        swapValueErrors.removeAll()
        dexInfos.removeAll()
        var allOperations: [Operation] = []
        let group = DispatchGroup()

        dexIds.forEach { dexId in
            group.enter()
            let quotesOperation = polkaswapOperationFactory
                .createPolkaswapQuoteOperation(dexId: dexId, params: quoteParams)

            quotesOperation.completionBlock = { [weak self, dexId, group] in
                guard let strongSelf = self else { return }
                DispatchQueue.global().sync(flags: .barrier) {
                    do {
                        var result = try quotesOperation.extractNoCancellableResultData()
                        result.dexId = dexId
                        strongSelf.swapValues.append(result)
                    } catch {
                        strongSelf.swapValueErrors.append(error)
                    }
                    group.leave()
                }
            }
            allOperations.append(quotesOperation)
        }
        operationManager.enqueue(operations: allOperations, in: .blockAfter)

        let workItem = DispatchWorkItem(flags: .barrier) { [weak self] in
            guard let self else {
                return
            }

            let rewardAssetAmount = self.swapValues.compactMap { BigUInt(string: $0.amount) }.max()
            let stakingPrecision = Int16(self.chainAsset.asset.precision)
            guard
                let rewardAssetAmount = rewardAssetAmount,
                let rewardChainAsset = self.rewardChainAsset,
                let stakingAmountDecimal = Decimal.fromSubstrateAmount(amount, precision: stakingPrecision),
                let receivedAmountDecimal = Decimal.fromSubstrateAmount(rewardAssetAmount, precision: Int16(rewardChainAsset.asset.precision))
            else {
                // Without a rate the estimates would be off by it: no calculator rather than a wrong one.
                let error = self.swapValueErrors.first ?? SoraRewardCalculatorServiceError.missingQuote
                self.failLoad(error, generation: generation)
                return
            }

            self.rewardAssetRate = receivedAmountDecimal / stakingAmountDecimal

            self.fetchTotalValidatorRewards(generation: generation)
        }

        group.notify(queue: .main, work: workItem)
    }

    private func fetchPolkaswapSettings(generation: Int) {
        let operation = settingsRepository.fetchAllOperation(with: RepositoryFetchOptions())

        operation.completionBlock = { [weak self] in
            do {
                guard let settings = try operation.extractNoCancellableResultData().first else {
                    self?.failLoad(SoraRewardCalculatorServiceError.missingPolkaswapSettings, generation: generation)
                    return
                }

                self?.polkaswapRemoteSettings = settings
                self?.dexIds = settings.availableDexIds.map { $0.code }

                self?.marketSource = SwapMarketSource(
                    fromAssetId: self?.chainAsset.asset.currencyId,
                    toAssetId: self?.rewardChainAsset?.asset.currencyId,
                    remoteSettings: settings
                )

                self?.marketSource?.didLoad([.smart])

                self?.fetchQuotes(generation: generation)
            } catch {
                self?.failLoad(error, generation: generation)
            }
        }

        operationManager.enqueue(operations: [operation], in: .transient)
    }

    private func fetchRewardChainAsset(generation: Int) {
        guard let assetName = chainAsset.chain.stakingSettings?.rewardAssetName else {
            failLoad(SoraRewardCalculatorServiceError.missingRewardAsset, generation: generation)
            return
        }

        chainAssetFetching.fetch(
            shouldUseCache: true,
            filters: [.assetName(assetName), .chainId(chainAsset.chain.chainId)],
            sortDescriptors: []
        ) { [weak self] result in
            switch result {
            case let .success(chainAssets):
                let named = chainAssets.first { $0.asset.symbol.lowercased() == assetName.lowercased() }
                guard let rewardChainAsset = named else {
                    self?.failLoad(SoraRewardCalculatorServiceError.missingRewardAsset, generation: generation)
                    return
                }

                self?.rewardChainAsset = rewardChainAsset

                self?.fetchPolkaswapSettings(generation: generation)
            case let .failure(error):
                self?.failLoad(error, generation: generation)
            case .none:
                self?.failLoad(BaseOperationError.parentOperationCancelled, generation: generation)
            }
        }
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

    /// Runs on `syncQueue`, as everything that reads or changes the pending requests.
    private func fetchInfoFactory(
        runCompletionIn queue: DispatchQueue?,
        executing closure: @escaping (Result<RewardCalculatorEngineProtocol, Error>) -> Void
    ) {
        let request = PendingRequest(resultClosure: closure, queue: queue)

        if let totalStake = totalStakeByEra, let rewardPoints = rewardPointsByEra, let validatorRewards = validatorRewardsByEra {
            deliver(totalStake: totalStake, rewardPoints: rewardPoints, validatorRewards: validatorRewards, to: request)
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
        guard let runtimeCodingService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) else {
            logger?.error(ChainRegistryError.runtimeMetadaUnavailable.localizedDescription)
            fail(request, with: ChainRegistryError.runtimeMetadaUnavailable)
            return
        }

        let durationWrapper = stakingDurationFactory.createDurationOperation(
            from: runtimeCodingService
        )

        let eraOperation = eraValidatorsService.fetchInfoOperation()

        let mapOperation = ClosureOperation<RewardCalculatorEngineProtocol> { [weak self] in
            guard let self else {
                throw ConvenienceError(error: "Service corrupted")
            }

            let eraStakersInfo = try eraOperation.extractNoCancellableResultData()
            let stakingDuration = try durationWrapper.targetOperation.extractNoCancellableResultData()

            return SoraRewardCalculatorEngine(
                totalStakeByEra: totalStake,
                rewardPointsByEra: rewardPoints,
                validatorRewardsByEra: validatorRewards,
                validators: eraStakersInfo.validators,
                chainAsset: self.chainAsset,
                eraDurationInSeconds: stakingDuration.era,
                rewardAssetRate: self.rewardAssetRate.or(1.0)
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
                failLoad(error, generation: generation)
            }
        }
    }
}

extension SoraRewardCalculatorService: RewardCalculatorServiceProtocol {
    func setup() {
        eraValidatorsService.setup()

        syncQueue.async {
            if !self.isActive {
                self.isActive = true
                self.hasStopped = false
                self.loadGeneration += 1
            }

            // Every setup reads everything again, as before: requests wait for that, not for a failure kept from
            // an earlier read.
            self.loadFailure = nil
            self.fetchRewardChainAsset(generation: self.loadGeneration)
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

// Kept out of the class body, which is long enough already.
extension SoraRewardCalculatorService {
    /// The requests still waiting, read on `syncQueue` in order with everything else; never read it there.
    var waitingRequestCount: Int {
        syncQueue.sync { pendingRequests.count }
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

    /// From any queue: the reward asset, its quote or the era tables of load `generation` could not be read.
    private func failLoad(_ error: Error, generation: Int) {
        syncQueue.async { [weak self] in
            self?.didFailLoad(error, generation: generation)
        }
    }
}
