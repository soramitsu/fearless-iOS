import Foundation
import RobinHood
import SSFModels

protocol AccountInfoUpdatingServiceProtocol: ApplicationServiceProtocol {
    func update(selectedMetaAccount: MetaAccountModel)
}

struct AccountInfoUpdatingEnvironment {
    var launch: (@escaping () async -> Void) -> Void = { operation in
        Task { await operation() }
    }
}

final class AccountInfoUpdatingService {
    private struct SubscriptionInfo {
        let token: UUID
        let chainAsset: ChainAsset
        let accountId: AccountId
        /// Subscriptions are stored by chain-asset key; a chain's removal finds all of its own by this id.
        let chainId: ChainModel.Id
        /// The service that attached the subscription holds it, so only that service can end it.
        let service: WalletRemoteSubscriptionServiceProtocol
    }

    private let chainRegistry: ChainRegistryProtocol
    private let substrateRemoteSubscriptionService: WalletRemoteSubscriptionServiceProtocol
    private let logger: LoggerProtocol?
    private let eventCenter: EventCenterProtocol
    private let environment: AccountInfoUpdatingEnvironment
    private let chainConnectionVisibilityHelper = ChainConnectionVisibilityHelper()
    private var chains: [ChainModel.Id: ChainModel] = [:]
    private var subscribedChains: [ChainAssetKey: SubscriptionInfo] = [:]
    /// How many times each chain was removed. An attach that a removal overtook is ended instead of stored.
    private var chainRemovals: [ChainModel.Id: Int] = [:]

    // Created with the service: a lazily created lock can be created twice by two first callers.
    private let readLock = ReaderWriterLock()

    private lazy var chainConnectionVisibilityHelper = {
        ChainConnectionVisibilityHelper()
    }()

    deinit {
        throttle()
    }

    init(
        selectedAccount: MetaAccountModel,
        chainRegistry: ChainRegistryProtocol,
        remoteSubscriptionService: WalletRemoteSubscriptionServiceProtocol,
        ethereumRemoteSubscriptionService _: WalletRemoteSubscriptionServiceProtocol,
        logger: LoggerProtocol?,
        eventCenter: EventCenterProtocol,
        environment: AccountInfoUpdatingEnvironment = AccountInfoUpdatingEnvironment()
    ) {
        self.selectedAccount = selectedAccount
        self.chainRegistry = chainRegistry
        substrateRemoteSubscriptionService = remoteSubscriptionService
        self.logger = logger
        self.eventCenter = eventCenter
        self.environment = environment
    }

    private func withStateLock<T>(_ operation: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return operation()
    }

    private func handle(changes: [DataProviderChange<ChainModel>], lifecycle: UUID) {
        withStateLock {
            guard isActive, lifecycleToken == lifecycle else { return }
            for change in changes {
                switch change {
                case let .insert(chain), let .update(chain):
                    chains[chain.chainId] = chain
                case let .delete(identifier):
                    chains[identifier] = nil
                }
            case let .update(chain):
                chain.chainAssets.forEach {
                    addSubscriptionIfNeeded(for: $0)
                }
            case let .delete(deletedIdentifier):
                removeChain(deletedIdentifier)
            }
            reconcileSubscriptions()
        }
    }

    private func addSubscriptionIfNeeded(for chainAsset: ChainAsset, closure: RemoteSubscriptionClosure? = nil) {
        // Taken before the attach: a removal of the chain during the attach must still end what it attaches.
        let removalsAtAttach = removalCount(of: chainAsset.chain.chainId)
        Task {
            guard let accountId = selectedMetaAccount.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
                logger?.error("Couldn't create account for chain \(chainAsset.chain.chainId)")
                return
            }
        }

            guard !chainAsset.chain.isEthereum else {
                return
            }

            let service = getRemoteSubscriptionService(for: chainAsset)
            let maybeSubscriptionId = await service.attachToAccountInfo(
                of: accountId,
                chainAsset: chainAsset,
                queue: nil,
                closure: closure
            )

            if let subsciptionId = maybeSubscriptionId {
                let subscription = SubscriptionInfo(
                    subscriptionId: subsciptionId,
                    accountId: accountId,
                    chainId: chainAsset.chain.chainId,
                    service: service
                )

                storeSubscription(
                    subscription,
                    for: chainAsset.uniqueKey(accountId: accountId),
                    removalsAtAttach: removalsAtAttach
                )
            }
        }
    }

    private func removalCount(of chainId: ChainModel.Id) -> Int {
        readLock.concurrentlyRead { chainRemovals[chainId, default: 0] }
    }

    /// Stores an attached subscription, unless its chain was removed while it was being attached (or the service is
    /// gone): nothing would ever end it then, so it is detached at once. Checked and stored under one write, so a
    /// removal either finds the subscription or the subscription sees the removal.
    private func storeSubscription(_ subscription: SubscriptionInfo, for key: ChainAssetKey, removalsAtAttach: Int) {
        readLock.exclusivelyWrite { [weak self] in
            if let self, self.chainRemovals[subscription.chainId, default: 0] == removalsAtAttach {
                self.subscribedChains[key] = subscription
                return
            }
            DispatchQueue.global(qos: .utility).async {
                subscription.service.detachFromAccountInfo(
                    for: subscription.subscriptionId,
                    chainAssetKey: key,
                    queue: nil,
                    closure: nil
                )
            }
        }
    }

    private func setSubscription(_ subscription: SubscriptionInfo?, for key: String) {
        readLock.exclusivelyWrite { [weak self] in
            self?.subscribedChains[key] = subscription
        }
    }

    private func getSubscription(for key: ChainAssetKey) -> SubscriptionInfo? {
        readLock.concurrentlyRead { subscribedChains[key] }
    }

    private func updateSubscription(for chainAsset: ChainAsset) {
        guard let accountId = selectedMetaAccount.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
            return
        }
        let key = chainAsset.uniqueKey(accountId: accountId)

        guard let subscriptionInfo = getSubscription(for: key) else {
            logger?.error("Expected to update subscription but not found for \(key)")
            return
        }

        subscriptionInfo.service.detachFromAccountInfo(
            for: subscriptionInfo.subscriptionId,
            chainAssetKey: key,
            queue: nil
        ) { [weak self] _ in
            self?.setSubscription(nil, for: key)
            self?.addSubscriptionIfNeeded(for: chainAsset) { result in
                switch result {
                case .success:
                    self.eventCenter.notify(with: WalletRemoteSubscriptionWasUpdatedEvent(chainAsset: subscription.chainAsset))
                case let .failure(error):
                    self.logger?.error("Can't update account subscription: \(error)")
                }
            }
        } : nil

        environment.launch { [weak self] in
            let identifier = await remote.attachToAccountInfo(
                of: subscription.accountId,
                chainAsset: subscription.chainAsset,
                queue: nil,
                closure: callback
            )
            let accepted = self?.withStateLock {
                guard let self, self.isActive,
                      self.subscribedChains[subscription.key]?.token == subscription.token else { return false }
                if let identifier {
                    var attached = subscription
                    attached.subscriptionId = identifier
                    self.subscribedChains[subscription.key] = attached
                } else {
                    self.subscribedChains[subscription.key] = nil
                }
                return true
            } ?? false
            if !accepted, let identifier {
                remote.detachFromAccountInfo(for: identifier, chainAssetKey: subscription.key, queue: nil, closure: nil)
            }
        }
    }

    /// A deleted chain is forgotten (a wallet change must not attach it again) and every subscription of its assets
    /// ends. A deletion carries the chain id, while subscriptions are stored by chain-asset key.
    private func removeChain(_ chainId: ChainModel.Id) {
        readLock.exclusivelyWrite { [weak self] in
            guard let self else { return }
            self.chains[chainId] = nil
            self.chainRemovals[chainId, default: 0] += 1
        }

        let keys = readLock.concurrentlyRead {
            subscribedChains.filter { $0.value.chainId == chainId }.map(\.key)
        }

        guard !keys.isEmpty else {
            logger?.error("Expected to remove subscriptions but found none for chain \(chainId)")
            return
        }

        keys.forEach { removeSubscription(for: $0) }
    }

    private func removeSubscription(for key: ChainAssetKey) {
        guard let subscriptionInfo = getSubscription(for: key) else {
            logger?.error("Expected to remove subscription but not found for \(key)")
            return
        }

        setSubscription(nil, for: key)

        subscriptionInfo.service.detachFromAccountInfo(
            for: subscriptionInfo.subscriptionId,
            chainAssetKey: key,
            queue: nil,
            closure: { [weak self] result in
                switch result {
                case .success:
                    self?.logger?.info("removed subscription for \(key)")
                case let .failure(error):
                    self?.logger?.error("Faced with error: \(error) when detach subscription")
                }
            }
        )
    }

    private func removeAllSubscriptions() {
        for key in Array(subscribedChains.keys) {
            removeSubscription(for: key)
        }
    }

    private func refreshSubscriptions(for chain: ChainModel) {
        guard isActive else { return }
        for asset in chain.chainAssets {
            guard let accountId = selectedAccount.fetch(for: chain.accountRequest())?.accountId else { continue }
            let key = asset.uniqueKey(accountId: accountId)
            guard let previous = subscribedChains[key], let identifier = previous.subscriptionId else { continue }
            let replacement = SubscriptionInfo(token: UUID(), chainAsset: asset, accountId: accountId)
            subscribedChains[key] = replacement
            substrateRemoteSubscriptionService.detachFromAccountInfo(
                for: identifier, chainAssetKey: key, queue: nil
            ) { [weak self] _ in
                self?.withStateLock {
                    guard let self, self.isActive,
                          self.subscribedChains[key]?.token == replacement.token else { return }
                    self.launchAttachment(replacement, publishUpdate: true)
                }
            }
        }
    }
}

extension AccountInfoUpdatingService: AccountInfoUpdatingServiceProtocol {
    func setup() {
        withStateLock {
            guard !isActive else { return }
            isActive = true
            lifecycleToken = UUID()
            let lifecycle = lifecycleToken
            chainRegistry.chainsSubscribe(self, runningInQueue: .global()) { [weak self] changes in
                self?.handle(changes: changes, lifecycle: lifecycle)
            }
            eventCenter.add(observer: self)
        }
    }

    func throttle() {
        withStateLock {
            guard isActive else { return }
            isActive = false
            lifecycleToken = UUID()
            removeAllSubscriptions()
            chains.removeAll()
            chainRegistry.chainsUnsubscribe(self)
            eventCenter.remove(observer: self)
        }
    }

    func update(selectedMetaAccount: MetaAccountModel) {
        withStateLock {
            removeAllSubscriptions()
            selectedAccount = selectedMetaAccount
            reconcileSubscriptions()
        }
    }
}

extension AccountInfoUpdatingService: EventVisitorProtocol {
    func processChainsUpdated(event: ChainsUpdatedEvent) {
        withStateLock {
            guard isActive else { return }
            for chain in event.updatedChains where chains[chain.chainId] != nil {
                chains[chain.chainId] = chain
            }
            reconcileSubscriptions()
            event.updatedChains.forEach { refreshSubscriptions(for: $0) }
        }
    }

    func processRuntimeSnapshorReady(event: RuntimeSnapshotReady) {
        withStateLock { refreshSubscriptions(for: event.chainModel) }
    }
}
