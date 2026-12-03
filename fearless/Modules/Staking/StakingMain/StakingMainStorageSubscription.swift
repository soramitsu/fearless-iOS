import Foundation
import RobinHood
import SSFModels

final class StakingMainStorageSubscription: RelaychainStakingLocalStorageSubscriber,
    RelaychainStakingLocalSubscriptionHandler, AnyProviderAutoCleaning {
    let stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol
    private weak var delegate: StakingMainInteractor?
    private var isActive = true

    init(delegate: StakingMainInteractor) {
        self.delegate = delegate
        stakingLocalSubscriptionFactory = delegate.stakingLocalSubscriptionFactory
    }

    func invalidate() { isActive = false }

    func handleLedgerInfo(result: Result<StakingLedger?, Error>, accountId: AccountId, chainId: ChainModel.Id) {
        guard isActive else { return }
        delegate?.handleLedgerInfo(result: result, accountId: accountId, chainId: chainId)
    }

    func handleNomination(result: Result<Nomination?, Error>, accountId: AccountId, chainId: ChainModel.Id) {
        guard isActive else { return }
        delegate?.handleNomination(result: result, accountId: accountId, chainId: chainId)
    }

    func handleValidator(result: Result<ValidatorPrefs?, Error>, accountId: AccountId, chainId: ChainModel.Id) {
        guard isActive else { return }
        delegate?.handleValidator(result: result, accountId: accountId, chainId: chainId)
    }

    func handlePayee(result: Result<RewardDestinationArg?, Error>, accountId: AccountId, chainId: ChainModel.Id) {
        guard isActive else { return }
        delegate?.handlePayee(result: result, accountId: accountId, chainId: chainId)
    }

    func handleTotalReward(
        result: Result<TotalRewardItem, Error>,
        for address: AccountAddress,
        api: ChainModel.BlockExplorer
    ) {
        guard isActive else { return }
        delegate?.handleTotalReward(result: result, for: address, api: api)
    }
}

final class StakingMainBalanceSubscription: AccountInfoSubscriptionAdapterHandler {
    private weak var delegate: StakingMainInteractor?
    private let id: UUID

    init(delegate: StakingMainInteractor, id: UUID) {
        self.delegate = delegate
        self.id = id
    }

    func handleAccountInfo(result: Result<AccountInfo?, Error>, accountId: AccountId, chainAsset: ChainAsset) {
        guard let delegate, delegate.accountSubscriptionId == id else { return }
        delegate.handleAccountInfo(result: result, accountId: accountId, chainAsset: chainAsset)
    }
}
