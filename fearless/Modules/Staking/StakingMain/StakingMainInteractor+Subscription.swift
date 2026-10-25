import Foundation
import RobinHood
import BigInt

import SSFUtils
import SSFModels

extension StakingMainInteractor {
    /// One stash's subscriptions. A new one is made whenever they are replaced, so a delivery checks that the
    /// subscription it was made for is still the current one: an address does not identify its network (Reef
    /// and Ternoa share prefix 42), and removing an observer does not revoke a delivery it already queued.
    struct StashSubscription {
        let id = UUID()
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
        clearTotalRewardSubscription()
        clear(dataProvider: &payeeProvider)
        clear(singleValueProvider: &rewardAnalyticsProvider)
        clear(streamableProvider: &controllerAccountProvider)

        if
            let stashItem = stashItem,
            let chainAsset = selectedChainAsset,
            let stashAccountId = try? AddressFactory.accountId(from: stashItem.stash, chain: chainAsset.chain),
            let controllerId = try? AddressFactory.accountId(from: stashItem.controller, chain: chainAsset.chain) {
            let subscription = StashSubscription(
                stash: stashAccountId,
                controller: controllerId,
                stashAddress: stashItem.stash
            )
            stashSubscription = subscription
            ledgerProvider = subscribeLedgerInfo(for: controllerId, chainAsset: chainAsset)
            nominatorProvider = subscribeNomination(for: stashAccountId, chainAsset: chainAsset)
            validatorProvider = subscribeValidator(for: stashAccountId, chainAsset: chainAsset)
            payeeProvider = subscribePayee(for: stashAccountId, chainAsset: chainAsset)

            if chainAsset.chain.externalApi?.staking != nil {
                totalRewardProvider = subscribeTotalReward(of: subscription, chainAsset: chainAsset)
            } else {
                let zeroReward = TotalRewardItem(address: stashItem.stash, amount: AmountDecimal(value: 0))
                presenter?.didReceive(totalReward: zeroReward)
            }

            subscribeToControllerAccount(of: subscription, chain: chainAsset.chain)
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

    private func clearTotalRewardSubscription() {
        if let observer = totalRewardObserver {
            totalRewardProvider?.removeObserver(observer)
        }
        totalRewardObserver = nil
        totalRewardProvider = nil
    }

    func clearStashControllerSubscription() {
        stashSubscription = nil
        clear(dataProvider: &ledgerProvider)
        clear(dataProvider: &nominatorProvider)
        clear(dataProvider: &validatorProvider)
        clearTotalRewardSubscription()
        clear(dataProvider: &payeeProvider)
        clear(singleValueProvider: &rewardAnalyticsProvider)
        if let observer = stashControllerObserver {
            stashControllerProvider?.removeObserver(observer)
        }
        stashControllerObserver = nil
        stashControllerProvider = nil
    }

    func performStashControllerSubscription() {
        guard let chainAsset = selectedChainAsset, chainAsset.stakingType?.isRelaychain == true else {
            return
        }

        guard let address = selectedAccount?.toAddress() else {
            presenter?.didReceive(stashItemError: ChainAccountFetchingError.accountNotExists)
            return
        }

        stashControllerProvider = subscribeStashItem(for: address, chainId: chainAsset.chain.chainId)
    }

    /// Both the persisted item and the provider are scoped to the network. Every registration owns a
    /// distinct observer: delayed provider registration must never consume its replacement's pending entry.
    private func subscribeStashItem(
        for address: AccountAddress,
        chainId: ChainModel.Id
    ) -> StreamableProvider<StashItem> {
        let provider = stakingLocalSubscriptionFactory.getStashItemProvider(for: address, chainId: chainId)
        let observer = NSObject()
        stashControllerObserver = observer

        let deliver: (Result<StashItem?, Error>) -> Void = { [weak self] result in
            guard let self, self.stashControllerObserver === observer,
                  self.isDelivery(for: chainId), self.selectedAccount?.toAddress() == address else {
                return
            }

            switch result {
            case let .success(stashItem):
                self.handle(stashItem: stashItem)
            case let .failure(error):
                self.presenter?.didReceive(stashItemError: error)
            }
        }

        provider.addObserver(
            observer,
            deliverOn: .main,
            executing: { changes in deliver(.success(changes.reduceToLastChange())) },
            failing: { error in deliver(.failure(error)) },
            options: StreamableProviderObserverOptions.substrateSource()
        )

        return provider
    }

    /// The stash's total reward, delivered only while `subscription` is the stash's current one.
    private func subscribeTotalReward(
        of subscription: StashSubscription,
        chainAsset: ChainAsset
    ) -> AnySingleValueProvider<TotalRewardItem>? {
        guard let provider = try? stakingLocalSubscriptionFactory.getTotalReward(
            for: subscription.stashAddress,
            chain: chainAsset.chain,
            assetPrecision: Int16(chainAsset.asset.precision)
        ) else {
            return nil
        }

        let observer = NSObject()
        totalRewardObserver = observer
        let deliver: (Result<TotalRewardItem, Error>) -> Void = { [weak self] result in
            guard let self, self.totalRewardObserver === observer,
                  !self.hasNoStakingNetwork, self.stashSubscription?.id == subscription.id else {
                return
            }

            switch result {
            case let .success(totalReward):
                self.presenter?.didReceive(totalReward: totalReward)
            case let .failure(error):
                self.presenter?.didReceive(totalReward: error)
            }
        }

        provider.addObserver(
            observer,
            deliverOn: .main,
            executing: { changes in
                if let totalReward = changes.reduceToLastChange() {
                    deliver(.success(totalReward))
                }
            },
            failing: { error in deliver(.failure(error)) },
            options: DataProviderObserverOptions(alwaysNotifyOnRefresh: true, waitsInProgressSyncOnAdd: false)
        )

        return provider
    }

    /// The controller's account, delivered only while `subscription` is the stash's current one: a stash can
    /// change its controller on the same network, and the old controller's delivery must not replace the new one.
    func subscribeToControllerAccount(of subscription: StashSubscription, chain: ChainModel) {
        guard controllerAccountProvider == nil else {
            return
        }

        let controllerAccountItemProvider = accountProviderFactory.createStreambleProvider(for: subscription.controller)

        controllerAccountProvider = controllerAccountItemProvider

        let isCurrent: (StakingMainInteractor) -> Bool = { interactor in
            interactor.isDelivery(for: chain.chainId) && interactor.stashSubscription?.id == subscription.id
        }

        let updateClosure: ([DataProviderChange<MetaAccountModel>]) -> Void = { [weak self] (changes: [DataProviderChange<MetaAccountModel>]) in
            guard let self, isCurrent(self) else {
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
            guard let self, isCurrent(self) else {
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
        url: URL
    ) {
        // The indexer's URL as well as the address: EVM parachains share one address, and each has its own indexer.
        guard
            !hasNoStakingNetwork,
            selectedAccount?.toAddress()?.lowercased() == address.lowercased(),
            selectedChainAsset?.chain.externalApi?.staking?.url == url
        else {
            return
        }

        presenter?.didReceieve(subqueryRewards: result, period: .week)
    }
}
