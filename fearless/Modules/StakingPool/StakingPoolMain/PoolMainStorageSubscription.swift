import RobinHood
import SSFModels

final class PoolMainStorageSubscription: RelaychainStakingLocalStorageSubscriber,
    RelaychainStakingLocalSubscriptionHandler, AnyProviderAutoCleaning {
    let stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol
    private weak var delegate: StakingPoolMainInteractor?
    private let isCurrent: () -> Bool
    private var isActive = true
    private var memberProvider: AnyDataProvider<DecodedPoolMember>?
    private var nominationProvider: AnyDataProvider<DecodedNomination>?
    private var eraProvider: AnyDataProvider<DecodedActiveEra>?

    init(
        factory: RelaychainStakingLocalSubscriptionFactoryProtocol,
        delegate: StakingPoolMainInteractor,
        isCurrent: @escaping () -> Bool
    ) {
        stakingLocalSubscriptionFactory = factory
        self.delegate = delegate
        self.isCurrent = isCurrent
    }

    deinit { clear() }

    func subscribeAccount(accountId: AccountId, chainAsset: ChainAsset) {
        clear(dataProvider: &memberProvider)
        memberProvider = subscribeToPoolMembers(for: accountId, chainAsset: chainAsset)
    }

    func subscribeEra(chainId: ChainModel.Id) {
        clear(dataProvider: &eraProvider)
        eraProvider = subscribeActiveEra(for: chainId)
    }

    func subscribePool(stash: AccountId, chainAsset: ChainAsset) {
        clearNomination()
        nominationProvider = subscribeNomination(for: stash, chainAsset: chainAsset)
    }

    func clearNomination() { clear(dataProvider: &nominationProvider) }

    func clear() {
        isActive = false
        clear(dataProvider: &memberProvider)
        clear(dataProvider: &nominationProvider)
        clear(dataProvider: &eraProvider)
    }

    func handlePoolMember(
        result: Result<StakingPoolMember?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard isActive, isCurrent() else { return }
        delegate?.handlePoolMember(result: result, accountId: accountId, chainId: chainId)
    }

    func handleNomination(
        result: Result<Nomination?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard isActive, isCurrent() else { return }
        delegate?.handleNomination(result: result, accountId: accountId, chainId: chainId)
    }

    func handleActiveEra(result: Result<ActiveEraInfo?, Error>, chainId: ChainModel.Id) {
        guard isActive, isCurrent() else { return }
        delegate?.handleActiveEra(result: result, chainId: chainId)
    }
}
