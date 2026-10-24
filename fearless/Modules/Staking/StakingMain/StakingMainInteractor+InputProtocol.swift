import Foundation
import SoraFoundation
import RobinHood
import SSFModels

extension StakingMainInteractor: StakingMainInteractorInputProtocol {
    func changeActiveState(_ isActive: Bool) {
        self.isActive = isActive

        if let selectedChain = selectedChainAsset?.chain,
           let selectedMetaAccount = selectedWalletSettings.value,
           let newSelectedAccount = selectedMetaAccount.fetch(for: selectedChain.accountRequest()),
           newSelectedAccount != selectedAccount {
            updateAfterSelectedAccountChange()
        }
    }

    func updatePrices() {
        guard let selectedChainAsset else {
            return
        }

        switchTo(selectedChainAsset)
        updateAfterSelectedAccountChange()
    }

    func saveNetworkInfoViewExpansion(isExpanded: Bool) {
        commonSettings.stakingNetworkExpansion = isExpanded
    }

    func setup() {
        setupSelectedAccountAndChainAsset()

        //  Only relaychain, check if it ever needed for parachain
        setupChainRemoteSubscription()
        setupAccountRemoteSubscription()

        sharedState.eraValidatorService.setup()
        sharedState.rewardCalculationService.setup()

        eraInfoOperationFactory = selectedChainAsset?.stakingType?.isParachain == true
            ? ParachainStakingInfoOperationFactory()
            : RelaychainStakingInfoOperationFactory()

        provideNewChain()
        provideSelectedAccount()

        guard
            let chainId = selectedChainAsset?.chain.chainId,
            let runtimeService = chainRegistry.getRuntimeProvider(for: chainId) else {
            return
        }

        //  Only relaychain
        provideMaxNominatorsPerValidator(from: runtimeService)

        performAccountInfoSubscription()

        //  Only relaychain
        performStashControllerSubscription()
        performNominatorLimitsSubscripion()

        // Parachain

        if let chainAsset = selectedChainAsset,
           let accountId = selectedWalletSettings.value?.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            delegatorStateProvider = subscribeToDelegatorState(
                for: chainAsset,
                accountId: accountId
            )

            if let address = try? AddressFactory.address(for: accountId, chain: chainAsset.chain) {
                subscribeRewardsAnalytics(for: address)
            }
        }

        fetchParachainInfo()

        //  Should be done by separate task
        provideRewardCalculator(from: sharedState.rewardCalculationService)
        provideEraStakersInfo(from: sharedState.eraValidatorService)

        provideNetworkStakingInfo()

        eventCenter.add(observer: self, dispatchIn: .main)

        applicationHandler.delegate = self

        presenter?.networkInfoViewExpansion(isExpanded: commonSettings.stakingNetworkExpansion)
    }

    func save(chainAsset: ChainAsset) {
        // Read now, from the settings the screen was built from: they publish what the asset shown stands in
        // for together with that asset, from the first setup on.
        let stored = stakingSettings.settings.stakingAsset
        let standIn = stakingSettings.standIn

        guard StakingAssetSettings.isNewChoice(
            chainAsset.chainAssetId,
            displayed: selectedChainAsset?.chainAssetId,
            stored: stored,
            standIn: standIn
        ) else {
            if StakingAssetSettings.isStandInOutdated(standIn, stored: stored) {
                resolveStakingAssetAgain()
            }
            return
        }

        stakingSettings.save(value: chainAsset, runningCompletionIn: .main) { [weak self] _ in
            // The picker lists networks as they were when it opened. Resolving again from storage keeps
            // one that chain sync disabled since then from becoming the active network.
            self?.resolveStakingAssetAgain()
        }
    }

    /// Resolves the staking asset again and moves the screen to the asset that resolution commits, or to a
    /// changed model of the network shown (its nodes, say). A superseded resolution is ignored: the save or
    /// setup that superseded it reports in its place, and a rebuild asked for here waits for that one.
    func resolveStakingAssetAgain(rebuildingUnchanged: Bool = false) {
        if rebuildingUnchanged {
            isRebuildPending = true
        }

        stakingSettings.resolveAndCommit(runningCompletionIn: .main) { [weak self] outcome in
            guard let self, !self.hasNoStakingNetwork else {
                return
            }

            switch outcome {
            case let .committed(chainAsset?):
                self.lastResolutionFailed = false
                self.hasRetriedFailedResolution = false

                let isShown = chainAsset.chainAssetId == self.selectedChainAsset?.chainAssetId &&
                    chainAsset.chain == self.selectedChainAsset?.chain
                guard self.isRebuildPending || !isShown else {
                    return
                }

                self.isRebuildPending = false
                // Moved off a network that can no longer be used (a fallback after the catalog disabled it, say):
                // the flows and screens opened for it close rather than go on under a screen showing another.
                let leavesUnusableNetwork = !isShown && self.selectedChainAsset.map { shown in
                    !(self.stakingSettings.usableChainIds?.contains(shown.chain.chainId) ?? true)
                } == true
                self.switchTo(chainAsset)
                self.updateAfterSelectedAccountChange()

                if leavesUnusableNetwork {
                    self.presenter?.didLeaveUnusableStakingNetwork()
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
    private func retryFailedResolution() {
        lastResolutionFailed = true

        guard !hasRetriedFailedResolution else {
            return
        }

        hasRetriedFailedResolution = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.resolveStakingAssetAgain()
        }
    }

    /// No enabled network offers staking to the wallet any more. Everything the screen ran for its last
    /// network stops, and the presenter closes the screen.
    private func stopForMissingStakingNetwork() {
        hasNoStakingNetwork = true

        selectedChainAsset.map { clearChainRemoteSubscription(for: $0.chain.chainId) }
        clearAccountRemoteSubscription()
        accountInfoSubscriptionAdapter.reset()
        clearStashControllerSubscription()
        clearNominatorsLimitProviders()
        clear(dataProvider: &delegatorStateProvider)
        collatorIds = nil
        sharedState.eraValidatorService.throttle()
        sharedState.rewardCalculationService.throttle()
        selectedChainAsset = nil

        presenter?.didReceiveMissingStakingNetwork()
    }

    private func switchTo(_ newSelectedChainAsset: ChainAsset) {
        switch newSelectedChainAsset.stakingType {
        case .relaychain, .sora, .ternoa:
            eraInfoOperationFactory = RelaychainStakingInfoOperationFactory()
        case .parachain:
            eraInfoOperationFactory = ParachainStakingInfoOperationFactory()

        case .none:
            break
        }

        selectedChainAsset.map { clearChainRemoteSubscription(for: $0.chain.chainId) }

        selectedChainAsset = newSelectedChainAsset

        setupChainRemoteSubscription()

        updateSharedState()

        provideNewChain()

        clear(dataProvider: &delegatorStateProvider)
        collatorIds = nil
        provideRewardChainAsset()

        clearNominatorsLimitProviders()
        performNominatorLimitsSubscripion()

        clearStashControllerSubscription()
        performStashControllerSubscription()

        guard
            let chainId = selectedChainAsset?.chain.chainId,
            let runtimeService = chainRegistry.getRuntimeProvider(for: chainId) else {
            return
        }

        provideEraStakersInfo(from: sharedState.eraValidatorService)
        provideNetworkStakingInfo()
        provideRewardCalculator(from: sharedState.rewardCalculationService)
        provideMaxNominatorsPerValidator(from: runtimeService)

        if
            let chainAsset = selectedChainAsset,
            let accountId = selectedWalletSettings.value?.fetch(for: chainAsset.chain.accountRequest())?.accountId,
            chainAsset.chain.isEthereumBased {
            delegatorStateProvider = subscribeToDelegatorState(
                for: chainAsset,
                accountId: accountId
            )

            if let address = try? AddressFactory.address(for: accountId, chain: chainAsset.chain) {
                subscribeRewardsAnalytics(for: address)
            }
        }

        fetchParachainInfo()
    }

    func fetchCollatorsDelegations(accountIds: [AccountId]) {
        let accountIdsClosure = { [accountIds] in
            accountIds
        }
        let chainAssetId = selectedChainAsset?.chainAssetId

        let delegationScheduledRequests = collatorOperationFactory
            .delegationScheduledRequests(accountIdsClosure: accountIdsClosure)

        delegationScheduledRequests.targetOperation.completionBlock = { [weak self] in
            let requests = try? delegationScheduledRequests.targetOperation.extractNoCancellableResultData()
            self?.onMainIfSelected(chainAssetId) { interactor in
                interactor.presenter?.didReceiveScheduledRequests(requests: requests)
            }
        }

        let bottomDelegationsOperation = collatorOperationFactory
            .collatorBottomDelegations(accountIdsClosure: accountIdsClosure)

        bottomDelegationsOperation.targetOperation.completionBlock = { [weak self] in
            let bottomDelegations = try? bottomDelegationsOperation.targetOperation.extractNoCancellableResultData()
            self?.onMainIfSelected(chainAssetId) { interactor in
                interactor.presenter?.didReceiveBottomDelegations(delegations: bottomDelegations)
            }
        }

        let topDelegationsOperation = collatorOperationFactory
            .collatorTopDelegations(accountIdsClosure: accountIdsClosure)

        topDelegationsOperation.targetOperation.completionBlock = { [weak self] in
            let topDelegations = try? topDelegationsOperation.targetOperation.extractNoCancellableResultData()
            self?.onMainIfSelected(chainAssetId) { interactor in
                interactor.presenter?.didReceiveTopDelegations(delegations: topDelegations)
            }
        }

        let operations = [
            delegationScheduledRequests.allOperations,
            bottomDelegationsOperation.allOperations,
            topDelegationsOperation.allOperations
        ].reduce([], +)

        operationManager.enqueue(operations: operations, in: .transient)
    }

    private func fetchParachainInfo() {
        let chainAssetId = selectedChainAsset?.chainAssetId
        let roundOperation = collatorOperationFactory.round()
        let currentBlockOperation = collatorOperationFactory.currentBlock()

        currentBlockOperation.targetOperation.completionBlock = { [weak self] in
            let currentBlock = try? currentBlockOperation.targetOperation.extractNoCancellableResultData()

            if let block = currentBlock, let currentBlockValue = UInt32(block) {
                self?.onMainIfSelected(chainAssetId) { interactor in
                    interactor.presenter?.didReceiveCurrentBlock(currentBlock: currentBlockValue)
                }
            }
        }

        roundOperation.targetOperation.completionBlock = { [weak self] in
            let roundInfo = try? roundOperation.targetOperation.extractNoCancellableResultData()
            self?.onMainIfSelected(chainAssetId) { interactor in
                interactor.presenter?.didReceiveRound(round: roundInfo)
            }
        }

        let operations = [
            roundOperation.allOperations,
            currentBlockOperation.allOperations
        ].reduce([], +)

        operationManager.enqueue(operations: operations, in: .transient)
    }

    private func updateAfterSelectedAccountChange() {
        guard isActive else {
            return
        }

        clearAccountRemoteSubscription()
        accountInfoSubscriptionAdapter.reset()
        clearStashControllerSubscription()

        clear(dataProvider: &delegatorStateProvider)
        collatorIds = nil

        guard let selectedChain = selectedChainAsset?.chain,
              let selectedMetaAccount = selectedWalletSettings.value,
              let newSelectedAccount = selectedMetaAccount.fetch(for: selectedChain.accountRequest()) else {
            // Resolving again moves to a network with an account. It stores a fallback only where the
            // stored choice is unusable for good, never over one on a disabled network.
            if selectedChainAsset != nil {
                resolveStakingAssetAgain()
            }

            return
        }

        presenter?.didReceive(selectedWallet: selectedMetaAccount)

        selectedAccount = newSelectedAccount
        setupAccountRemoteSubscription()
        performAccountInfoSubscription()
        provideSelectedAccount()
        performStashControllerSubscription()
        fetchParachainInfo()

        if
            let chainAsset = selectedChainAsset,
            let accountId = selectedWalletSettings.value?.fetch(for: chainAsset.chain.accountRequest())?.accountId,
            chainAsset.chain.isEthereumBased {
            delegatorStateProvider = subscribeToDelegatorState(
                for: chainAsset,
                accountId: accountId
            )

            if let address = try? AddressFactory.address(for: accountId, chain: chainAsset.chain) {
                subscribeRewardsAnalytics(for: address)
            }
        } else {
            presenter?.didReceive(delegationInfos: [])
        }
    }
}

extension StakingMainInteractor: EventVisitorProtocol {
    func processSelectedAccountChanged(event _: SelectedAccountChanged) {
        updateAfterSelectedAccountChange()
    }

    func processEraStakersInfoChanged(event _: EraStakersInfoChanged) {
        // Every era validators service posts this, another staking screen's among them.
        guard !hasNoStakingNetwork else {
            return
        }

        provideNetworkStakingInfo()
        provideEraStakersInfo(from: sharedState.eraValidatorService)
        provideRewardCalculator(from: sharedState.rewardCalculationService)
    }

    /// A node change can leave a network without a usable node, which the mapper then disables, or make
    /// the stored choice usable again. The screen is rebuilt for a change to its own network.
    func processChainsUpdated(event: ChainsUpdatedEvent) {
        guard !hasNoStakingNetwork else {
            return
        }

        let updatedChainIds = Set(event.updatedChains.map(\.chainId))
        let isOwnNetwork = selectedChainAsset.map { updatedChainIds.contains($0.chain.chainId) } ?? false
        let storedChainId = stakingSettings.settings.stakingAsset?.chainId
        let isStoredNetwork = storedChainId.map { updatedChainIds.contains($0) } ?? false

        // With nothing shown yet, or after a failed resolution, any change may make a network usable.
        guard isOwnNetwork || isStoredNetwork || selectedChainAsset == nil || lastResolutionFailed else {
            return
        }

        resolveStakingAssetAgain(rebuildingUnchanged: isOwnNetwork)
    }

    /// Chain sync can disable the active network, or bring the stored choice back, while this screen
    /// is open. Resolve the staking asset again and move to it only if it changed.
    func processChainSyncDidComplete(event: ChainSyncDidComplete) {
        guard !hasNoStakingNetwork else {
            return
        }

        let affected = Set(
            [selectedChainAsset?.chain.chainId, stakingSettings.settings.stakingAsset?.chainId].compactMap { $0 }
        )
        let changed = event.newOrUpdatedChains + event.removedChains
        guard
            selectedChainAsset == nil || lastResolutionFailed ||
            changed.contains(where: { affected.contains($0.chainId) })
        else {
            return
        }

        resolveStakingAssetAgain()
    }
}

extension StakingMainInteractor: ApplicationHandlerDelegate {
    func didReceiveDidBecomeActive(notification _: Notification) {
        totalRewardProvider?.refresh()
        rewardAnalyticsProvider?.refresh()
    }
}
