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
        updateAfterChainAssetSave()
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
        guard selectedChainAsset?.chainAssetId != chainAsset.chainAssetId else {
            return
        }

        stakingSettings.save(value: chainAsset, runningCompletionIn: .main) { [weak self] _ in
            // The picker lists networks as they were when it opened. Resolving again from storage keeps
            // one that chain sync disabled since then from becoming the active network.
            self?.stakingSettings.setup(runningCompletionIn: .main) { _ in
                self?.updateAfterChainAssetSave()
                self?.updateAfterSelectedAccountChange()
            }
        }
    }

    private func updateAfterChainAssetSave() {
        guard let newSelectedChainAsset = stakingSettings.value else {
            return
        }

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

        let delegationScheduledRequests = collatorOperationFactory
            .delegationScheduledRequests(accountIdsClosure: accountIdsClosure)

        delegationScheduledRequests.targetOperation.completionBlock = { [weak self] in
            let requests = try? delegationScheduledRequests.targetOperation.extractNoCancellableResultData()
            DispatchQueue.main.async {
                self?.presenter?.didReceiveScheduledRequests(requests: requests)
            }
        }

        let bottomDelegationsOperation = collatorOperationFactory
            .collatorBottomDelegations(accountIdsClosure: accountIdsClosure)

        bottomDelegationsOperation.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                let bottomDelegations = try? bottomDelegationsOperation.targetOperation.extractNoCancellableResultData()
                self?.presenter?.didReceiveBottomDelegations(delegations: bottomDelegations)
            }
        }

        let topDelegationsOperation = collatorOperationFactory
            .collatorTopDelegations(accountIdsClosure: accountIdsClosure)

        topDelegationsOperation.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                let topDelegations = try? topDelegationsOperation.targetOperation.extractNoCancellableResultData()
                self?.presenter?.didReceiveTopDelegations(delegations: topDelegations)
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
        let roundOperation = collatorOperationFactory.round()
        let currentBlockOperation = collatorOperationFactory.currentBlock()

        currentBlockOperation.targetOperation.completionBlock = { [weak self] in
            let currentBlock = try? currentBlockOperation.targetOperation.extractNoCancellableResultData()

            if let block = currentBlock, let currentBlockValue = UInt32(block) {
                DispatchQueue.main.async {
                    self?.presenter?.didReceiveCurrentBlock(currentBlock: currentBlockValue)
                }
            }
        }

        roundOperation.targetOperation.completionBlock = { [weak self] in
            let roundInfo = try? roundOperation.targetOperation.extractNoCancellableResultData()
            DispatchQueue.main.async {
                self?.presenter?.didReceiveRound(round: roundInfo)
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
            sharedState.settings.performSetup { [weak self] result in
                switch result {
                case let .success(chainAsset):
                    if let chainAsset = chainAsset {
                        self?.save(chainAsset: chainAsset)
                    }
                case let .failure(error):
                    self?.logger?.error("updateAfterSelectedAccountChange: \(error)")
                }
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
        provideNetworkStakingInfo()
        provideEraStakersInfo(from: sharedState.eraValidatorService)
        provideRewardCalculator(from: sharedState.rewardCalculationService)
    }

    func processChainsUpdated(event: ChainsUpdatedEvent) {
        guard event.updatedChains.contains(where: {
            $0.identifier == selectedChainAsset?.chain.identifier
        }) else { return }
        updateAfterChainAssetSave()
        updateAfterSelectedAccountChange()
    }

    /// Chain sync can disable the active network, or bring the stored choice back, while this screen
    /// is open. Resolve the staking asset again and move to it only if it changed.
    func processChainSyncDidComplete(event: ChainSyncDidComplete) {
        let affected = Set(
            [selectedChainAsset?.chain.chainId, stakingSettings.settings.stakingAsset?.chainId].compactMap { $0 }
        )
        let changed = event.newOrUpdatedChains + event.removedChains
        guard changed.contains(where: { affected.contains($0.chainId) }) else {
            return
        }

        stakingSettings.setup(runningCompletionIn: .main) { [weak self] _ in
            guard let self, self.stakingSettings.value?.chainAssetId != self.selectedChainAsset?.chainAssetId else {
                return
            }

            self.updateAfterChainAssetSave()
            self.updateAfterSelectedAccountChange()
        }
    }
}

extension StakingMainInteractor: ApplicationHandlerDelegate {
    func didReceiveDidBecomeActive(notification _: Notification) {
        totalRewardProvider?.refresh()
        rewardAnalyticsProvider?.refresh()
    }
}
