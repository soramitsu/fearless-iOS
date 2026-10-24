import Foundation
import RobinHood
import BigInt

import SSFUtils
import SSFModels

extension StakingMainInteractor {
    struct StashSubscription {
        let stash: AccountId
        let controller: AccountId
        let stashAddress: AccountAddress
    }

    /// Whether a subscription's delivery is for the network the screen shows now. One the provider queued
    /// for the network the screen has left, or before it stopped, is dropped: removing an observer does not
    /// revoke a delivery it already queued.
    func isDelivery(for chainId: ChainModel.Id) -> Bool {
        !hasNoStakingNetwork && selectedChainAsset?.chain.chainId == chainId
    }

    func handle(stashItem: StashItem?) {
        stashSubscription = nil
        clear(dataProvider: &ledgerProvider)
        clear(dataProvider: &nominatorProvider)
        clear(dataProvider: &validatorProvider)
        clear(singleValueProvider: &totalRewardProvider)
        clear(dataProvider: &payeeProvider)
        clear(singleValueProvider: &rewardAnalyticsProvider)
        clear(streamableProvider: &controllerAccountProvider)

        if
            let stashItem = stashItem,
            let chainAsset = selectedChainAsset,
            let stashAccountId = try? AddressFactory.accountId(from: stashItem.stash, chain: chainAsset.chain),
            let controllerId = try? AddressFactory.accountId(from: stashItem.controller, chain: chainAsset.chain) {
            stashSubscription = StashSubscription(stash: stashAccountId, controller: controllerId, stashAddress: stashItem.stash)
            ledgerProvider = subscribeLedgerInfo(for: controllerId, chainAsset: chainAsset)
            nominatorProvider = subscribeNomination(for: stashAccountId, chainAsset: chainAsset)
            validatorProvider = subscribeValidator(for: stashAccountId, chainAsset: chainAsset)
            payeeProvider = subscribePayee(for: stashAccountId, chainAsset: chainAsset)

            if chainAsset.chain.externalApi?.staking != nil {
                totalRewardProvider = subscribeTotalReward(
                    for: stashItem.stash,
                    chain: chainAsset.chain,
                    assetPrecision: Int16(chainAsset.asset.precision)
                )
            } else {
                let zeroReward = TotalRewardItem(address: stashItem.stash, amount: AmountDecimal(value: 0))
                presenter?.didReceive(totalReward: zeroReward)
            }

            subscribeToControllerAccount(address: stashItem.controller, chain: chainAsset.chain)
            subscribeRewardsAnalytics(for: stashItem.stash)
        }

        presenter?.didReceive(stashItem: stashItem)
    }

    func performAccountInfoSubscription() {
        // The screen's network, not the settings' value: a picker choice is published there before it is
        // resolved again.
        guard
            let selectedAccount = selectedWalletSettings.value,
            let chainAsset = selectedChainAsset else {
            presenter?.didReceive(balanceError: PersistentValueSettingsError.missingValue)
            return
        }

        guard let accountResponse = selectedAccount.fetch(
            for: chainAsset.chain.accountRequest()
        ) else {
            presenter?.didReceive(balanceError: ChainAccountFetchingError.accountNotExists)
            return
        }

        accountInfoSubscriptionAdapter.subscribe(
            chainAsset: chainAsset,
            accountId: accountResponse.accountId,
            handler: self
        )
    }

    func clearStashControllerSubscription() {
        stashSubscription = nil
        clear(dataProvider: &ledgerProvider)
        clear(dataProvider: &nominatorProvider)
        clear(dataProvider: &validatorProvider)
        clear(singleValueProvider: &totalRewardProvider)
        clear(dataProvider: &payeeProvider)
        clear(singleValueProvider: &rewardAnalyticsProvider)
        clear(streamableProvider: &stashControllerProvider)
    }

    func performStashControllerSubscription() {
        guard selectedChainAsset?.stakingType?.isRelaychain == true else {
            return
        }

        guard let address = selectedAccount?.toAddress() else {
            presenter?.didReceive(stashItemError: ChainAccountFetchingError.accountNotExists)
            return
        }

        stashControllerProvider = subscribeStashItemProvider(for: address)
    }

    func subscribeToControllerAccount(address: AccountAddress, chain: ChainModel) {
        guard controllerAccountProvider == nil, let accountId = try? AddressFactory.accountId(from: address, chain: chain) else {
            return
        }

        let controllerAccountItemProvider = accountProviderFactory.createStreambleProvider(for: accountId)

        controllerAccountProvider = controllerAccountItemProvider

        let updateClosure: ([DataProviderChange<MetaAccountModel>]) -> Void = { [weak self] (changes: [DataProviderChange<MetaAccountModel>]) in
            guard let self, self.isDelivery(for: chain.chainId) else {
                return
            }

            if
                let controller = changes.reduceToLastChange(),
                let accountItem = controller.fetch(for: chain.accountRequest()) {
                self.presenter?.didReceiveControllerAccount(result: .success(accountItem))
            } else {
                self.presenter?.didReceiveControllerAccount(result: .success(nil))
            }
        }

        let failureClosure = { [weak self] (error: Error) in
            guard let self, self.isDelivery(for: chain.chainId) else {
                return
            }

            self.presenter?.didReceiveControllerAccount(result: .failure(error))
        }

        let options = StreamableProviderObserverOptions()
        controllerAccountItemProvider.addObserver(
            self,
            deliverOn: .main,
            executing: updateClosure,
            failing: failureClosure,
            options: options
        )
    }

    func clearNominatorsLimitProviders() {
        clear(dataProvider: &minNominatorBondProvider)
        clear(dataProvider: &counterForNominatorsProvider)
        clear(dataProvider: &maxNominatorsCountProvider)
    }

    func performNominatorLimitsSubscripion() {
        guard selectedChainAsset?.stakingType?.isRelaychain == true else {
            return
        }

        guard let chainId = selectedChainAsset?.chain.chainId else {
            return
        }

        minNominatorBondProvider = subscribeToMinNominatorBond(for: chainId)
        counterForNominatorsProvider = subscribeToCounterForNominators(for: chainId)
        maxNominatorsCountProvider = subscribeMaxNominatorsCount(for: chainId)
    }

    func subscribeRewardsAnalytics(for address: AccountAddress) {
        if let analyticsURL = selectedChainAsset?.chain.externalApi?.staking?.url,
           selectedChainAsset?.stakingType?.isParachain == true,
           let chainAsset = selectedChainAsset {
            rewardAnalyticsProvider = try? subscribeWeaklyRewardAnalytics(chainAsset: chainAsset, for: address, url: analyticsURL)
        } else {
            presenter?.didReceieve(
                subqueryRewards: .success(nil),
                period: .week
            )
        }
    }
}

extension StakingMainInteractor: ParachainStakingLocalStorageSubscriber, ParachainStakingLocalSubscriptionHandler {
    func handleDelegatorState(
        result: Result<ParachainStakingDelegatorState?, Error>,
        chainAsset: ChainAsset,
        accountId _: AccountId
    ) {
        guard
            !hasNoStakingNetwork,
            chainAsset == selectedChainAsset else {
            return
        }
        switch result {
        case let .success(delegatorState):
            handleDelegatorState(delegatorState: delegatorState, chainAsset: chainAsset)
        case let .failure(error):
            logger?.error(error.localizedDescription)
        }
    }

    func handleDelegationScheduledRequests(
        result _: Result<[ParachainStakingScheduledRequest]?, Error>,
        chainAsset: ChainAsset,
        accountId _: AccountId
    ) {
        guard isDelivery(for: chainAsset.chain.chainId), let collatorIds = collatorIds else {
            return
        }
        fetchCollatorsDelegations(accountIds: collatorIds)
    }
}

extension StakingMainInteractor: RelaychainStakingLocalStorageSubscriber, RelaychainStakingLocalSubscriptionHandler,
    AnyProviderAutoCleaning {
    func handleStashItem(result: Result<StashItem?, Error>, for address: AccountAddress) {
        guard !hasNoStakingNetwork, selectedAccount?.toAddress() == address else {
            return
        }

        switch result {
        case let .success(stashItem):
            handle(stashItem: stashItem)
            presenter?.didReceive(stashItem: stashItem)
        case let .failure(error):
            presenter?.didReceive(stashItemError: error)
        }
    }

    func handleLedgerInfo(
        result: Result<StakingLedger?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard isDelivery(for: chainId), accountId == stashSubscription?.controller else {
            return
        }

        switch result {
        case let .success(ledgerInfo):
            presenter?.didReceive(ledgerInfo: ledgerInfo)
        case let .failure(error):
            presenter?.didReceive(ledgerInfoError: error)
        }
    }

    func handleNomination(
        result: Result<Nomination?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard isDelivery(for: chainId), accountId == stashSubscription?.stash else {
            return
        }

        switch result {
        case let .success(nomination):
            presenter?.didReceive(nomination: nomination)
        case let .failure(error):
            presenter?.didReceive(nominationError: error)
        }
    }

    func handleValidator(
        result: Result<ValidatorPrefs?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard isDelivery(for: chainId), accountId == stashSubscription?.stash else {
            return
        }

        switch result {
        case let .success(validatorPrefs):
            presenter?.didReceive(validatorPrefs: validatorPrefs)
        case let .failure(error):
            presenter?.didReceive(validatorError: error)
        }
    }

    func handlePayee(
        result: Result<RewardDestinationArg?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard isDelivery(for: chainId), accountId == stashSubscription?.stash else {
            return
        }

        switch result {
        case let .success(payee):
            presenter?.didReceive(payee: payee)
        case let .failure(error):
            presenter?.didReceive(payeeError: error)
        }
    }

    func handleTotalReward(
        result: Result<TotalRewardItem, Error>,
        for address: AccountAddress,
        api _: ChainModel.BlockExplorer
    ) {
        // A stash address is the network's own: another network's has another prefix.
        guard !hasNoStakingNetwork, address == stashSubscription?.stashAddress else {
            return
        }

        switch result {
        case let .success(totalReward):
            presenter?.didReceive(totalReward: totalReward)
        case let .failure(error):
            presenter?.didReceive(totalReward: error)
        }
    }

    func handleMinNominatorBond(result: Result<BigUInt?, Error>, chainId: ChainModel.Id) {
        guard isDelivery(for: chainId) else {
            return
        }

        presenter?.didReceiveMinNominatorBond(result: result)
    }

    func handleCounterForNominators(result: Result<UInt32?, Error>, chainId: ChainModel.Id) {
        guard isDelivery(for: chainId) else {
            return
        }

        presenter?.didReceiveCounterForNominators(result: result)
    }

    func handleMaxNominatorsCount(result: Result<UInt32?, Error>, chainId: ChainModel.Id) {
        guard isDelivery(for: chainId) else {
            return
        }

        presenter?.didReceiveMaxNominatorsCount(result: result)
    }
}

extension StakingMainInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(
        result: Result<AccountInfo?, Error>,
        accountId: AccountId,
        chainAsset: ChainAsset
    ) {
        guard
            !hasNoStakingNetwork,
            chainAsset.chainAssetId == selectedChainAsset?.chainAssetId,
            selectedWalletSettings.value?.fetch(for: chainAsset.chain.accountRequest())?.accountId == accountId
        else {
            return
        }

        switch result {
        case let .success(accountInfo):
            presenter?.didReceive(accountInfo: accountInfo)
        case let .failure(error):
            presenter?.didReceive(balanceError: error)
        }
    }
}

extension StakingMainInteractor: StakingAnalyticsLocalStorageSubscriber,
    StakingAnalyticsLocalSubscriptionHandler {
    func handleWeaklyRewardAnalytics(
        result: Result<[SubqueryRewardItemData]?, Error>,
        address: AccountAddress,
        url _: URL
    ) {
        guard !hasNoStakingNetwork, selectedAccount?.toAddress()?.lowercased() == address.lowercased() else {
            return
        }

        presenter?.didReceieve(subqueryRewards: result, period: .week)
    }
}
