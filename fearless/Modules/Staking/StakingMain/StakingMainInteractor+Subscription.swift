import Foundation
import RobinHood
import BigInt

import SSFUtils
import SSFModels

extension StakingMainInteractor {
    func handle(stashItem: StashItem?) {
        clearStashStorageSubscription()

        if
            let stashItem = stashItem,
            let chainAsset = selectedChainAsset,
            let stashAccountId = try? AddressFactory.accountId(from: stashItem.stash, chain: chainAsset.chain),
            let controllerId = try? AddressFactory.accountId(from: stashItem.controller, chain: chainAsset.chain) {
            self.stashAccountId = stashAccountId
            controllerAccountId = controllerId
            let subscription = StakingMainStorageSubscription(delegate: self)
            stashSubscription = subscription
            ledgerProvider = subscription.subscribeLedgerInfo(for: controllerId, chainAsset: chainAsset)
            nominatorProvider = subscription.subscribeNomination(for: stashAccountId, chainAsset: chainAsset)
            validatorProvider = subscription.subscribeValidator(for: stashAccountId, chainAsset: chainAsset)
            payeeProvider = subscription.subscribePayee(for: stashAccountId, chainAsset: chainAsset)

            if chainAsset.chain.externalApi?.staking != nil {
                totalRewardProvider = subscription.subscribeTotalReward(
                    for: stashItem.stash,
                    chain: chainAsset.chain,
                    assetPrecision: Int16(chainAsset.asset.precision)
                )
            } else {
                let zeroReward = TotalRewardItem(address: stashItem.stash, amount: AmountDecimal(value: 0))
                presenter?.didReceive(totalReward: zeroReward)
            }

            subscribeToControllerAccount(address: stashItem.controller, chain: chainAsset.chain)
        }

        presenter?.didReceive(stashItem: stashItem)
    }

    func performAccountInfoSubscription() {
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

        let subscriptionId = UUID()
        accountSubscriptionId = subscriptionId
        let subscription = StakingMainBalanceSubscription(delegate: self, id: subscriptionId)
        balanceSubscription = subscription
        accountInfoSubscriptionAdapter.subscribe(
            chainAsset: chainAsset,
            accountId: accountResponse.accountId,
            handler: subscription
        )
    }

    func clearStashStorageSubscription() {
        stashContextId = UUID()
        stashSubscription?.invalidate()
        if let subscription = stashSubscription {
            subscription.clear(dataProvider: &ledgerProvider)
            subscription.clear(dataProvider: &nominatorProvider)
            subscription.clear(dataProvider: &validatorProvider)
            subscription.clear(singleValueProvider: &totalRewardProvider)
            subscription.clear(dataProvider: &payeeProvider)
        }
        stashSubscription = nil
        stashAccountId = nil
        controllerAccountId = nil
        clear(streamableProvider: &controllerAccountProvider)
    }

    func clearStashControllerSubscription() {
        clearStashStorageSubscription()
        if let observer = stashControllerObserver {
            stashControllerProvider?.removeObserver(observer)
        }
        stashControllerObserver = nil
        stashControllerProvider = nil
    }

    func performStashControllerSubscription() {
        if let observer = stashControllerObserver {
            stashControllerProvider?.removeObserver(observer)
            stashControllerObserver = nil
            stashControllerProvider = nil
        }

        guard let chainAsset = selectedChainAsset, chainAsset.stakingType?.isRelaychain == true else {
            return
        }

        guard let address = selectedAccount?.toAddress() else {
            presenter?.didReceive(stashItemError: ChainAccountFetchingError.accountNotExists)
            return
        }

        stashControllerProvider = subscribeStashItem(for: address, chainId: chainAsset.chain.chainId)
    }

    private func subscribeStashItem(
        for address: AccountAddress,
        chainId: ChainModel.Id
    ) -> StreamableProvider<StashItem> {
        let provider = stakingLocalSubscriptionFactory.getStashItemProvider(for: address, chainId: chainId)
        let observer = NSObject()
        stashControllerObserver = observer

        let deliver: (Result<StashItem?, Error>) -> Void = { [weak self, weak observer] result in
            guard let self, let observer, self.stashControllerObserver === observer,
                  self.selectedChainAsset?.chain.chainId == chainId, self.selectedAccount?.toAddress() == address else {
                return
            }

            self.handleStashItem(result: result, for: address)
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

    func subscribeToControllerAccount(address: AccountAddress, chain: ChainModel) {
        guard controllerAccountProvider == nil, let accountId = try? AddressFactory.accountId(
            from: address,
            chain: chain
        ) else {
            return
        }

        let controllerAccountItemProvider = accountProviderFactory.createStreambleProvider(for: accountId)

        controllerAccountProvider = controllerAccountItemProvider

        let contextId = stashContextId
        let updateClosure: ([DataProviderChange<MetaAccountModel>])
            -> Void = { [weak self] (changes: [DataProviderChange<MetaAccountModel>]) in
                guard let self, self.stashContextId == contextId else { return }
                if
                    let controller = changes.reduceToLastChange(),
                    let accountItem = controller.fetch(for: chain.accountRequest()) {
                    self.presenter?.didReceiveControllerAccount(result: .success(accountItem))
                } else {
                    self.presenter?.didReceiveControllerAccount(result: .success(nil))
                }
            }

        let failureClosure = { [weak self] (error: Error) in
            guard let self, self.stashContextId == contextId else { return }
            self.presenter?.didReceiveControllerAccount(result: .failure(error))
            return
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

}

extension StakingMainInteractor: RelaychainStakingLocalStorageSubscriber, RelaychainStakingLocalSubscriptionHandler,
    AnyProviderAutoCleaning {
    func handleStashItem(result: Result<StashItem?, Error>, for address: AccountAddress) {
        guard selectedAccount?.toAddress() == address else {
            return
        }

        switch result {
        case let .success(stashItem):
            handle(stashItem: stashItem)
        case let .failure(error):
            presenter?.didReceive(stashItemError: error)
        }
    }

    func handleLedgerInfo(
        result: Result<StakingLedger?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard selectedChainAsset?.chain.chainId == chainId, controllerAccountId == accountId else { return }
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
        guard selectedChainAsset?.chain.chainId == chainId, stashAccountId == accountId else { return }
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
        guard selectedChainAsset?.chain.chainId == chainId, stashAccountId == accountId else { return }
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
        guard selectedChainAsset?.chain.chainId == chainId, stashAccountId == accountId else { return }
        switch result {
        case let .success(payee):
            presenter?.didReceive(payee: payee)
        case let .failure(error):
            presenter?.didReceive(payeeError: error)
        }
    }

    func handleTotalReward(
        result: Result<TotalRewardItem, Error>,
        for _: AccountAddress,
        api _: ChainModel.BlockExplorer
    ) {
        switch result {
        case let .success(totalReward):
            presenter?.didReceive(totalReward: totalReward)
        case let .failure(error):
            presenter?.didReceive(totalReward: error)
        }
    }

    func handleMinNominatorBond(result: Result<BigUInt?, Error>, chainId: ChainModel.Id) {
        guard selectedChainAsset?.chain.chainId == chainId else { return }
        presenter?.didReceiveMinNominatorBond(result: result)
    }

    func handleCounterForNominators(result: Result<UInt32?, Error>, chainId: ChainModel.Id) {
        guard selectedChainAsset?.chain.chainId == chainId else { return }
        presenter?.didReceiveCounterForNominators(result: result)
    }

    func handleMaxNominatorsCount(result: Result<UInt32?, Error>, chainId: ChainModel.Id) {
        guard selectedChainAsset?.chain.chainId == chainId else { return }
        presenter?.didReceiveMaxNominatorsCount(result: result)
    }
}

extension StakingMainInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(
        result: Result<AccountInfo?, Error>,
        accountId: AccountId,
        chainAsset: ChainAsset
    ) {
        guard selectedChainAsset?.chainAssetId == chainAsset.chainAssetId,
              selectedAccount?.accountId == accountId else { return }
        switch result {
        case let .success(accountInfo):
            presenter?.didReceive(accountInfo: accountInfo)
        case let .failure(error):
            presenter?.didReceive(balanceError: error)
        }
    }
}
