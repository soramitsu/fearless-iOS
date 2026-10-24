import UIKit
import SSFUtils
import RobinHood
import SoraKeystore
import SSFModels

final class StakingPoolMainInteractor: RuntimeConstantFetching {
    // MARK: - Private properties

    private weak var output: StakingPoolMainInteractorOutput?
    private let accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol
    private let selectedWalletSettings: SelectedWalletSettings
    private var stakingPoolOperationFactory: StakingPoolOperationFactoryProtocol
    private let settings: StakingAssetSettings
    private var rewardCalculationService: RewardCalculatorServiceProtocol
    private var chainAsset: ChainAsset
    private var wallet: MetaAccountModel
    private let operationManager: OperationManagerProtocol
    private let stakingServiceFactory: StakingServiceFactoryProtocol
    private let logger: LoggerProtocol?
    private let commonSettings: SettingsManagerProtocol
    private var eraValidatorService: EraValidatorServiceProtocol
    private let chainRegistry: ChainRegistryProtocol
    private var eraCountdownOperationFactory: EraCountdownOperationFactoryProtocol
    private let eventCenter: EventCenterProtocol
    private(set) var stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol
    private let poolStakingAccountUpdatingService: PoolStakingAccountUpdatingServiceProtocol
    private let stakingAccountUpdatingService: StakingAccountUpdatingServiceProtocol
    private var accountOperationFactory: AccountOperationFactoryProtocol
    private var existentialDepositService: ExistentialDepositServiceProtocol
    private var validatorOperationFactory: ValidatorOperationFactoryProtocol
    private let stakingRemoteSubscriptionService: StakingRemoteSubscriptionServiceProtocol

    private var poolMemberProvider: AnyDataProvider<DecodedPoolMember>?
    private var nominationProvider: AnyDataProvider<DecodedNomination>?
    private var activeEraProvider: AnyDataProvider<DecodedActiveEra>?

    private var chainSubscriptionId: UUID?
    /// Set once no enabled network offers nomination pools to the wallet: the screen is closing.
    private var hasNoStakingNetwork = false
    /// A rebuild of the network shown, asked for by a resolution a later one superseded.
    private var isRebuildPending = false
    private var lastResolutionFailed = false
    private var hasRetriedFailedResolution = false

    deinit {
        clearChainRemoteSubscription(for: chainAsset)
    }

    init(
        accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol,
        selectedWalletSettings: SelectedWalletSettings,
        settings: StakingAssetSettings,
        stakingPoolOperationFactory: StakingPoolOperationFactoryProtocol,
        rewardCalculationService: RewardCalculatorServiceProtocol,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        operationManager: OperationManagerProtocol,
        stakingServiceFactory: StakingServiceFactoryProtocol,
        logger: LoggerProtocol?,
        commonSettings: SettingsManagerProtocol,
        eraValidatorService: EraValidatorServiceProtocol,
        chainRegistry: ChainRegistryProtocol,
        eraCountdownOperationFactory: EraCountdownOperationFactoryProtocol,
        eventCenter: EventCenterProtocol,
        stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol,
        poolStakingAccountUpdatingService: PoolStakingAccountUpdatingServiceProtocol,
        accountOperationFactory: AccountOperationFactoryProtocol,
        existentialDepositService: ExistentialDepositServiceProtocol,
        validatorOperationFactory: ValidatorOperationFactoryProtocol,
        stakingAccountUpdatingService: StakingAccountUpdatingServiceProtocol,
        stakingRemoteSubscriptionService: StakingRemoteSubscriptionServiceProtocol
    ) {
        self.accountInfoSubscriptionAdapter = accountInfoSubscriptionAdapter
        self.selectedWalletSettings = selectedWalletSettings
        self.settings = settings
        self.stakingPoolOperationFactory = stakingPoolOperationFactory
        self.rewardCalculationService = rewardCalculationService
        self.chainAsset = chainAsset
        self.wallet = wallet
        self.operationManager = operationManager
        self.stakingServiceFactory = stakingServiceFactory
        self.logger = logger
        self.commonSettings = commonSettings
        self.eraValidatorService = eraValidatorService
        self.chainRegistry = chainRegistry
        self.eraCountdownOperationFactory = eraCountdownOperationFactory
        self.eventCenter = eventCenter
        self.stakingLocalSubscriptionFactory = stakingLocalSubscriptionFactory
        self.poolStakingAccountUpdatingService = poolStakingAccountUpdatingService
        self.accountOperationFactory = accountOperationFactory
        self.existentialDepositService = existentialDepositService
        self.validatorOperationFactory = validatorOperationFactory
        self.stakingAccountUpdatingService = stakingAccountUpdatingService
        self.stakingRemoteSubscriptionService = stakingRemoteSubscriptionService
    }

    /// `subscribedChainAsset` is the asset the subscription was attached for: detaching it with another
    /// chain's id or staking type leaves it attached.
    func clearChainRemoteSubscription(for subscribedChainAsset: ChainAsset) {
        if let chainSubscriptionId = chainSubscriptionId {
            stakingRemoteSubscriptionService.detachFromGlobalData(
                for: chainSubscriptionId,
                chainId: subscribedChainAsset.chain.chainId,
                queue: nil,
                closure: nil,
                stakingType: subscribedChainAsset.stakingType
            )

            self.chainSubscriptionId = nil
        }
    }

    func setupChainRemoteSubscription() {
        chainSubscriptionId = stakingRemoteSubscriptionService.attachToGlobalData(
            for: chainAsset.chain.chainId,
            queue: nil,
            closure: nil,
            stakingType: chainAsset.stakingType
        )
    }

    private func updateAfterSelectedAccountChange() {
        guard !hasNoStakingNetwork, let newSelectedWallet = SelectedWalletSettings.shared.value else {
            return
        }

        stakingAccountUpdatingService.clearSubscription()
        poolStakingAccountUpdatingService.clearSubscription()
        clear(dataProvider: &poolMemberProvider)
        clear(dataProvider: &nominationProvider)
        clear(dataProvider: &activeEraProvider)
        clearChainRemoteSubscription(for: chainAsset)

        wallet = newSelectedWallet

        if let accountId = newSelectedWallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            accountInfoSubscriptionAdapter.subscribe(chainAsset: chainAsset, accountId: accountId, handler: self)
            try? poolStakingAccountUpdatingService.setupSubscription(
                for: accountId,
                chainAsset: chainAsset,
                chainFormat: chainAsset.chain.chainFormat,
                stakingType: .relaychain
            )
            poolMemberProvider = subscribeToPoolMembers(for: accountId, chainAsset: chainAsset)

            fetchPendingRewards()
        }

        output?.didReceive(wallet: newSelectedWallet)

        fetchStakeInfo()

        activeEraProvider = subscribeActiveEra(for: chainAsset.chain.chainId)
        setupChainRemoteSubscription()
    }

    private func fetchRewardCalculator() {
        let chainAssetId = chainAsset.chainAssetId
        // The service asked, as well as the network: a rebuild for the same network (a node change, say)
        // replaces the service, and the stopped one's answer must not erase what its replacement delivers.
        let service = rewardCalculationService
        let fetchRewardCalculatorOperation = service.fetchCalculatorOperation()

        fetchRewardCalculatorOperation.completionBlock = { [weak self] in
            let rewardCalculatorEngine = try? fetchRewardCalculatorOperation.extractNoCancellableResultData()

            self?.onMainIfSelected(chainAssetId) { interactor in
                guard (interactor.rewardCalculationService as AnyObject) === (service as AnyObject) else {
                    return
                }

                interactor.output?.didReceive(rewardCalculatorEngine: rewardCalculatorEngine)
            }
        }

        operationManager.enqueue(operations: [fetchRewardCalculatorOperation], in: .transient)
    }

    private func fetchStakeInfo() {
        guard let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
            return
        }

        let chainAssetId = chainAsset.chainAssetId

        let stakeInfoOperation = stakingPoolOperationFactory.fetchStakingPoolMembers(accountId: accountId)

        stakeInfoOperation.targetOperation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                do {
                    let stakeInfo = try stakeInfoOperation.targetOperation.extractNoCancellableResultData()
                    interactor.output?.didReceive(stakeInfo: stakeInfo)
                } catch {
                    interactor.output?.didReceiveError(.stakeInfoError(error: error))
                }
            }
        }

        operationManager.enqueue(operations: stakeInfoOperation.allOperations, in: .transient)
    }

    private func fetchPoolRewards(poolId: String) {
        let chainAssetId = chainAsset.chainAssetId
        let stakeInfoOperation = stakingPoolOperationFactory.fetchPoolRewardsOperation(poolId: poolId)

        stakeInfoOperation.targetOperation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                do {
                    let poolRewards = try stakeInfoOperation.targetOperation.extractNoCancellableResultData()
                    interactor.output?.didReceive(poolRewards: poolRewards)
                } catch {
                    interactor.output?.didReceiveError(.poolRewardsError(error: error))
                }
            }
        }

        operationManager.enqueue(operations: stakeInfoOperation.allOperations, in: .transient)
    }

    private func fetchPoolInfo(poolId: String) {
        let chainAssetId = chainAsset.chainAssetId
        let fetchPoolInfoOperation = stakingPoolOperationFactory.fetchBondedPoolOperation(poolId: poolId)
        fetchPoolInfoOperation.targetOperation.completionBlock = { [weak self] in
            do {
                let stakingPool = try fetchPoolInfoOperation.targetOperation.extractNoCancellableResultData()

                self?.onMainIfSelected(chainAssetId) { $0.output?.didReceive(stakingPool: stakingPool) }
            } catch {}
        }

        operationManager.enqueue(operations: fetchPoolInfoOperation.allOperations, in: .transient)
    }

    func provideEraStakersInfo() {
        let chainAssetId = chainAsset.chainAssetId
        // As for the calculator: only the service that is still the screen's answers.
        let service = eraValidatorService
        let operation = service.fetchInfoOperation()

        operation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                guard (interactor.eraValidatorService as AnyObject) === (service as AnyObject) else {
                    return
                }

                do {
                    let info = try operation.extractNoCancellableResultData()
                    interactor.output?.didReceive(eraStakersInfo: info)
                    interactor.fetchEraCompletionTime()
                } catch {
                    interactor.output?.didReceiveError(.eraStakersInfoError(error: error))
                }
            }
        }

        operationManager.enqueue(operations: [operation], in: .transient)
    }

    func fetchEraCompletionTime() {
        let chainId = chainAsset.chain.chainId
        let chainAssetId = chainAsset.chainAssetId

        guard let runtimeService = chainRegistry.getRuntimeProvider(for: chainId) else {
            output?.didReceive(eraCountdownResult: .failure(ChainRegistryError.runtimeMetadaUnavailable))
            return
        }

        guard let connection = chainRegistry.getConnection(for: chainId) else {
            output?.didReceive(eraCountdownResult: .failure(ChainRegistryError.connectionUnavailable))
            return
        }

        let operationWrapper = eraCountdownOperationFactory.fetchCountdownOperationWrapper(
            for: connection,
            runtimeService: runtimeService
        )

        operationWrapper.targetOperation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                do {
                    let result = try operationWrapper.targetOperation.extractNoCancellableResultData()
                    interactor.output?.didReceive(eraCountdownResult: .success(result))
                } catch {
                    interactor.output?.didReceive(eraCountdownResult: .failure(error))
                }
            }
        }
        operationManager.enqueue(operations: operationWrapper.allOperations, in: .transient)
    }

    private func fetchNetworkInfo() {
        let chainAssetId = chainAsset.chainAssetId
        let fetchMinJoinBondOperation = stakingPoolOperationFactory.fetchMinJoinBondOperation()
        let fetchMinCreateBondOperation = stakingPoolOperationFactory.fetchMinCreateBondOperation()
        let maxStakingPoolsCountOperation = stakingPoolOperationFactory.fetchMaxStakingPoolsCount()
        let maxPoolsMembersOperation = stakingPoolOperationFactory.fetchMaxPoolMembers()
        let existingPoolsCountOperation = stakingPoolOperationFactory.fetchCounterForBondedPools()
        let maxPoolMembersPerPoolOperation = stakingPoolOperationFactory.fetchMaxPoolMembersPerPool()

        let mapOperation = ClosureOperation<StakingPoolNetworkInfo> {
            let minJoinBond = try? fetchMinJoinBondOperation.targetOperation.extractNoCancellableResultData()
            let minCreateBond = try? fetchMinCreateBondOperation.targetOperation.extractNoCancellableResultData()
            let maxPoolsCount = try? maxStakingPoolsCountOperation.targetOperation.extractNoCancellableResultData()
            let maxPoolsMembers = try? maxPoolsMembersOperation.targetOperation.extractNoCancellableResultData()
            let existingPoolsCount = try? existingPoolsCountOperation.targetOperation.extractNoCancellableResultData()
            let maxPoolMembersPerPool = try? maxPoolMembersPerPoolOperation.targetOperation.extractNoCancellableResultData()

            return StakingPoolNetworkInfo(
                minJoinBond: minJoinBond,
                minCreateBond: minCreateBond,
                existingPoolsCount: existingPoolsCount,
                possiblePoolsCount: maxPoolsCount,
                maxMembersInPool: maxPoolMembersPerPool,
                maxPoolsMembers: maxPoolsMembers
            )
        }

        mapOperation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                do {
                    let networkInfo = try mapOperation.extractNoCancellableResultData()
                    interactor.output?.didReceive(networkInfo: networkInfo)
                } catch {
                    interactor.output?.didReceiveError(.networkInfoError(error: error))
                }
            }
        }

        let dependencies = [fetchMinJoinBondOperation.targetOperation,
                            fetchMinCreateBondOperation.targetOperation,
                            maxStakingPoolsCountOperation.targetOperation,
                            maxPoolsMembersOperation.targetOperation,
                            existingPoolsCountOperation.targetOperation,
                            maxPoolMembersPerPoolOperation.targetOperation]

        dependencies.forEach {
            mapOperation.addDependency($0)
        }

        var allOperations: [Operation] = [mapOperation]
        allOperations.append(contentsOf: fetchMinJoinBondOperation.allOperations)
        allOperations.append(contentsOf: fetchMinCreateBondOperation.allOperations)
        allOperations.append(contentsOf: maxStakingPoolsCountOperation.allOperations)
        allOperations.append(contentsOf: maxPoolsMembersOperation.allOperations)
        allOperations.append(contentsOf: existingPoolsCountOperation.allOperations)
        allOperations.append(contentsOf: maxPoolMembersPerPoolOperation.allOperations)

        operationManager.enqueue(
            operations: allOperations,
            in: .transient
        )
    }

    private func fetchPendingRewards() {
        guard let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
            return
        }

        let chainAssetId = chainAsset.chainAssetId

        let pendingRewardsOperation = stakingPoolOperationFactory.fetchPendingRewards(accountId: accountId)
        pendingRewardsOperation.targetOperation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                do {
                    let result = try pendingRewardsOperation.targetOperation.extractNoCancellableResultData()
                    interactor.output?.didReceive(pendingRewards: result)
                } catch {
                    interactor.output?.didReceive(pendingRewardsError: error)
                }
            }
        }
        operationManager.enqueue(operations: pendingRewardsOperation.allOperations, in: .transient)
    }
}

// MARK: - Network switch

private extension StakingPoolMainInteractor {
    func updateDependencies() {
        let chainRegistry = ChainRegistryFacade.sharedRegistry

        let storageOperationFactory = StorageRequestFactory(
            remoteFactory: StorageKeyFactory(),
            operationManager: operationManager
        )

        let identityOperationFactory = IdentityOperationFactory(requestFactory: storageOperationFactory)

        let rewardOperationFactory = RewardOperationFactory.factory(chain: chainAsset.chain)

        let collatorOperationFactory = ParachainCollatorOperationFactory(
            asset: chainAsset.asset,
            chain: chainAsset.chain,
            storageRequestFactory: storageOperationFactory,
            identityOperationFactory: identityOperationFactory,
            subqueryOperationFactory: rewardOperationFactory,
            chainRegistry: chainRegistry
        )

        // Every service bound to a chain is replaced together; the outgoing ones stop.
        do {
            let eraValidatorService = try stakingServiceFactory.createEraValidatorService(
                for: chainAsset.chain
            )

            let rewardCalculatorService = try stakingServiceFactory.createRewardCalculatorService(
                for: chainAsset,
                assetPrecision: Int16(chainAsset.asset.precision),
                validatorService: eraValidatorService,
                collatorOperationFactory: collatorOperationFactory
            )

            self.eraValidatorService.throttle()
            rewardCalculationService.throttle()

            self.eraValidatorService = eraValidatorService
            rewardCalculationService = rewardCalculatorService

            eraValidatorService.setup()
            rewardCalculatorService.setup()
        } catch {
            logger?.error("Couldn't create shared state")
        }

        let requestFactory = StorageRequestFactory(
            remoteFactory: StorageKeyFactory(),
            operationManager: operationManager
        )

        let stakingPoolOperationFactory = StakingPoolOperationFactory(
            chainAsset: chainAsset,
            storageRequestFactory: requestFactory,
            chainRegistry: chainRegistry
        )

        self.stakingPoolOperationFactory = stakingPoolOperationFactory

        validatorOperationFactory = RelaychainValidatorOperationFactory(
            asset: chainAsset.asset,
            chain: chainAsset.chain,
            eraValidatorService: eraValidatorService,
            rewardService: rewardCalculationService,
            storageRequestFactory: storageOperationFactory,
            identityOperationFactory: identityOperationFactory,
            chainRegistry: chainRegistry
        )

        accountOperationFactory = AccountOperationFactory(
            requestFactory: requestFactory,
            chainRegistry: chainRegistry,
            chainId: chainAsset.chain.chainId
        )

        existentialDepositService = ExistentialDepositService(
            operationManager: operationManager,
            chainRegistry: chainRegistry,
            chainId: chainAsset.chain.chainId
        )
    }

    func switchTo(_ newChainAsset: ChainAsset) {
        clearChainRemoteSubscription(for: chainAsset)

        chainAsset = newChainAsset

        updateDependencies()

        updateWithChainAsset(newChainAsset)
    }

    /// Resolves the asset again and moves the screen to the asset that resolution commits, or to a changed
    /// model of the network shown (its nodes, say). A superseded resolution is ignored: the save or setup
    /// that superseded it reports in its place, and a rebuild asked for here waits for that one.
    func resolveStakingAssetAgain(rebuildingUnchanged: Bool = false) {
        if rebuildingUnchanged {
            isRebuildPending = true
        }

        settings.resolveAndCommit(runningCompletionIn: .main) { [weak self] outcome in
            guard let self, !self.hasNoStakingNetwork else {
                return
            }

            switch outcome {
            case let .committed(chainAsset?):
                self.lastResolutionFailed = false
                self.hasRetriedFailedResolution = false

                let isShown = chainAsset.chainAssetId == self.chainAsset.chainAssetId &&
                    chainAsset.chain == self.chainAsset.chain
                guard self.isRebuildPending || !isShown else {
                    return
                }

                self.isRebuildPending = false
                // Moved off a network that can no longer be used (a fallback after the catalog disabled it, say):
                // the flows and screens opened for it close rather than go on under a screen showing another.
                let leavesUnusableNetwork = !isShown &&
                    !(self.settings.usableChainIds?.contains(self.chainAsset.chain.chainId) ?? true)
                self.switchTo(chainAsset)
                self.updateAfterSelectedAccountChange()

                if leavesUnusableNetwork {
                    self.output?.didLeaveUnusableStakingNetwork()
                }
            case .committed(nil):
                self.stopForMissingStakingNetwork()
            case .superseded:
                break
            case let .failed(error):
                self.logger?.error("Staking asset resolution failed: \(error)")
                self.retryFailedResolution()
            }
        }
    }

    /// A failed resolution (a storage read) leaves the screen on what it showed, which may now be disabled:
    /// try once more shortly, and until a resolution commits, any chain event resolves again.
    func retryFailedResolution() {
        lastResolutionFailed = true

        guard !hasRetriedFailedResolution else {
            return
        }

        hasRetriedFailedResolution = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.resolveStakingAssetAgain()
        }
    }

    /// No enabled network offers nomination pools to the wallet any more. Everything the screen ran for
    /// its last network stops, and the presenter closes the screen.
    func stopForMissingStakingNetwork() {
        hasNoStakingNetwork = true

        stakingAccountUpdatingService.clearSubscription()
        poolStakingAccountUpdatingService.clearSubscription()
        accountInfoSubscriptionAdapter.reset()
        clear(dataProvider: &poolMemberProvider)
        clear(dataProvider: &nominationProvider)
        clear(dataProvider: &activeEraProvider)
        clearChainRemoteSubscription(for: chainAsset)
        eraValidatorService.throttle()
        rewardCalculationService.throttle()

        output?.didReceiveMissingStakingNetwork()
    }

    /// Whether a result requested for `chainAssetId` is still for the screen's network. Results for a
    /// network the screen has since left are dropped. Main queue only.
    func isSelected(_ chainAssetId: ChainAssetId) -> Bool {
        !hasNoStakingNetwork && chainAsset.chainAssetId == chainAssetId
    }

    /// Runs `body` on main if the screen still shows the network `chainAssetId` was requested for.
    func onMainIfSelected(_ chainAssetId: ChainAssetId, _ body: @escaping (StakingPoolMainInteractor) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isSelected(chainAssetId) else {
                return
            }

            body(self)
        }
    }
}

// MARK: - StakingPoolMainInteractorInput

extension StakingPoolMainInteractor: StakingPoolMainInteractorInput {
    func setup(with output: StakingPoolMainInteractorOutput) {
        self.output = output

        updateWithChainAsset(chainAsset)

        rewardCalculationService.setup()

        fetchRewardCalculator()
        fetchStakeInfo()

        // Selection changes happen on main: handling events anywhere else raced them.
        eventCenter.add(observer: self, dispatchIn: .main)
    }

    func updateWithChainAsset(_ chainAsset: ChainAsset) {
        output?.didReceive(rewardCalculatorEngine: nil)
        output?.didReceive(stakeInfo: nil)
        output?.didReceive(stakingPool: nil)
        output?.didReceive(poolAccountInfo: nil)
        output?.didReceive(accountInfo: nil)
        clear(dataProvider: &poolMemberProvider)
        clear(dataProvider: &nominationProvider)
        clear(dataProvider: &activeEraProvider)

        poolStakingAccountUpdatingService.clearSubscription()
        stakingAccountUpdatingService.clearSubscription()
        clearChainRemoteSubscription(for: self.chainAsset)

        self.chainAsset = chainAsset

        if let wallet = selectedWalletSettings.value,
           let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            accountInfoSubscriptionAdapter.subscribe(chainAsset: chainAsset, accountId: accountId, handler: self)
            poolMemberProvider = subscribeToPoolMembers(for: accountId, chainAsset: chainAsset)
            try? poolStakingAccountUpdatingService.setupSubscription(
                for: accountId,
                chainAsset: chainAsset,
                chainFormat: chainAsset.chain.chainFormat,
                stakingType: .relaychain
            )

            fetchPendingRewards()
        }

        output?.didReceive(chainAsset: chainAsset)

        fetchRewardCalculator()
        fetchNetworkInfo()
        fetchStakeInfo()
        provideEraStakersInfo()
        setupChainRemoteSubscription()

        activeEraProvider = subscribeActiveEra(for: chainAsset.chain.chainId)

        let chainAssetId = chainAsset.chainAssetId

        if let runtimeService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) {
            fetchCompoundConstant(
                for: .nominationPoolsPalletId,
                runtimeCodingService: runtimeService,
                operationManager: operationManager
            ) { [weak self] (result: Result<Data, Error>) in
                self?.onMainIfSelected(chainAssetId) { $0.output?.didReceive(palletIdResult: result) }
            }
        } else {
            output?.didReceive(palletIdResult: .failure(ChainRegistryError.runtimeMetadaUnavailable))
        }

        existentialDepositService.fetchExistentialDeposit(chainAsset: chainAsset) { [weak self] result in
            self?.onMainIfSelected(chainAssetId) { $0.output?.didReceive(existentialDepositResult: result) }
        }
    }

    func save(chainAsset: ChainAsset) {
        // Read now, from the settings the screen was built from: they publish what the asset shown stands in
        // for together with that asset, from the first setup on.
        let stored = settings.settings.stakingAsset
        let standIn = settings.standIn

        guard StakingAssetSettings.isNewChoice(
            chainAsset.chainAssetId,
            displayed: self.chainAsset.chainAssetId,
            stored: stored,
            standIn: standIn
        ) else {
            if StakingAssetSettings.isStandInOutdated(standIn, stored: stored) {
                resolveStakingAssetAgain()
            }
            return
        }

        settings.save(value: chainAsset, runningCompletionIn: .main) { [weak self] _ in
            // The picker lists networks as they were when it opened. Resolving again from storage keeps
            // one that chain sync disabled since then from becoming the active network.
            self?.resolveStakingAssetAgain()
        }
    }

    func saveNetworkInfoViewExpansion(isExpanded: Bool) {
        commonSettings.stakingNetworkExpansion = isExpanded
    }

    func fetchPoolBalance(poolRewardAccountId: AccountId) {
        let chainAssetId = chainAsset.chainAssetId
        let fetchAccountInfoOperation = accountOperationFactory.createAccountInfoFetchOperation(poolRewardAccountId)

        fetchAccountInfoOperation.targetOperation.completionBlock = { [weak self] in
            let poolAccountInfo = try? fetchAccountInfoOperation.targetOperation.extractNoCancellableResultData()

            self?.onMainIfSelected(chainAssetId) { $0.output?.didReceive(poolAccountInfo: poolAccountInfo) }
        }

        operationManager.enqueue(operations: fetchAccountInfoOperation.allOperations, in: .transient)
    }

    func fetchPoolNomination(poolStashAccountId: AccountId) {
        do {
            try stakingAccountUpdatingService.setupSubscription(
                for: poolStashAccountId,
                chainAsset: chainAsset,
                chainFormat: chainAsset.chain.chainFormat,
                stakingType: .relaychain
            )
        } catch {
            output?.didReceiveError(.nominationError(error: error))
        }

        nominationProvider = subscribeNomination(for: poolStashAccountId, chainAsset: chainAsset)
    }
}

extension StakingPoolMainInteractor: AnyProviderAutoCleaning {}

extension StakingPoolMainInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(
        result: Result<AccountInfo?, Error>,
        accountId: AccountId,
        chainAsset: ChainAsset
    ) {
        guard isSelected(chainAsset.chainAssetId) else {
            return
        }

        guard wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId == accountId else {
            return
        }

        switch result {
        case let .success(accountInfo):
            output?.didReceive(accountInfo: accountInfo)
        case let .failure(error):
            output?.didReceiveError(.balanceError(error: error))
        }
    }
}

extension StakingPoolMainInteractor: EventVisitorProtocol {
    func processSelectedAccountChanged(event _: SelectedAccountChanged) {
        updateAfterSelectedAccountChange()
    }

    /// Chain sync can disable the active network, or bring the stored choice back, while this screen
    /// is open. Resolve the staking asset again and move to it only if it changed.
    func processChainSyncDidComplete(event: ChainSyncDidComplete) {
        guard !hasNoStakingNetwork else {
            return
        }

        let affected = Set([chainAsset.chain.chainId, settings.settings.stakingAsset?.chainId].compactMap { $0 })
        let changed = event.newOrUpdatedChains + event.removedChains
        guard lastResolutionFailed || changed.contains(where: { affected.contains($0.chainId) }) else {
            return
        }

        resolveStakingAssetAgain()
    }

    /// A node change can leave a network without a usable node, which the mapper then disables, or make
    /// the stored choice usable again. The screen is rebuilt for a change to its own network.
    func processChainsUpdated(event: ChainsUpdatedEvent) {
        guard !hasNoStakingNetwork else {
            return
        }

        let updatedChainIds = Set(event.updatedChains.map(\.chainId))
        let isOwnNetwork = updatedChainIds.contains(chainAsset.chain.chainId)
        let isStoredNetwork = settings.settings.stakingAsset.map { updatedChainIds.contains($0.chainId) } ?? false

        guard isOwnNetwork || isStoredNetwork || lastResolutionFailed else {
            return
        }

        resolveStakingAssetAgain(rebuildingUnchanged: isOwnNetwork)
    }
}

extension StakingPoolMainInteractor: RelaychainStakingLocalStorageSubscriber, RelaychainStakingLocalSubscriptionHandler {
    func handlePoolMember(
        result: Result<StakingPoolMember?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard !hasNoStakingNetwork, chainAsset.chain.chainId == chainId,
              wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId == accountId else {
            return
        }

        // Delivered on a later turn of the main queue, which a network switch can come before: only to the
        // screen that still shows this network and account.
        let chainAssetId = chainAsset.chainAssetId
        let deliver: (@escaping (StakingPoolMainInteractor) -> Void) -> Void = { body in
            self.onMainIfSelected(chainAssetId) { interactor in
                guard interactor.wallet.fetch(for: interactor.chainAsset.chain.accountRequest())?.accountId == accountId else {
                    return
                }

                body(interactor)
            }
        }

        switch result {
        case let .success(poolMember):
            if let poolId = poolMember?.poolId.value {
                fetchPoolInfo(poolId: poolId.description)
                fetchPoolRewards(poolId: poolId.description)
            }

            fetchPendingRewards()

            deliver { $0.output?.didReceive(stakeInfo: poolMember) }
        case let .failure(error):
            deliver { $0.output?.didReceiveError(.stakeInfoError(error: error)) }
        }
    }

    func handleNomination(result: Result<Nomination?, Error>, accountId _: AccountId, chainId: ChainModel.Id) {
        // A subscription of a network the screen has left can still deliver.
        guard !hasNoStakingNetwork, chainId == chainAsset.chain.chainId else {
            return
        }

        switch result {
        case let .success(nomination):
            output?.didReceive(nomination: nomination)
        case let .failure(error):
            output?.didReceiveError(.nominationError(error: error))
        }
    }

    func handleActiveEra(result: Result<ActiveEraInfo?, Error>, chainId: ChainModel.Id) {
        guard !hasNoStakingNetwork, chainId == chainAsset.chain.chainId else {
            return
        }

        switch result {
        case let .success(eraInfo):
            output?.didReceive(era: eraInfo?.index)
        case let .failure(error):
            output?.didReceiveError(.eraStakersInfoError(error: error))
        }
    }
}
