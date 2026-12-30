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
        var subscriptionId: String?

        var key: ChainAssetKey { chainAsset.uniqueKey(accountId: accountId) }
    }

    private let stateLock = NSRecursiveLock()
    /// Chain changes wait for `stateLock` and the registry. On the global queue every waiting change
    /// held one of the shared threads, until none was left for the registry to answer with.
    private let chainChangesQueue = DispatchQueue(label: "co.jp.soramitsu.accountInfo.chainChanges")
    private var selectedAccount: MetaAccountModel
    var selectedMetaAccount: MetaAccountModel {
        withStateLock { selectedAccount }
    }

    private let chainRegistry: ChainRegistryProtocol
    private let substrateRemoteSubscriptionService: WalletRemoteSubscriptionServiceProtocol
    private let logger: LoggerProtocol?
    private let eventCenter: EventCenterProtocol
    private let environment: AccountInfoUpdatingEnvironment
    private let chainConnectionVisibilityHelper = ChainConnectionVisibilityHelper()
    private var chains: [ChainModel.Id: ChainModel] = [:]
    private var subscribedChains: [ChainAssetKey: SubscriptionInfo] = [:]
    private var isActive = false
    private var lifecycleToken = UUID()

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
            }
            reconcileSubscriptions()
        }
    }

    // State transitions reserve ownership before launching asynchronous work.
    // The token also prevents a late result from replacing a newer subscription.
    private func reconcileSubscriptions() {
        guard isActive else { return }
        let available = chainRegistry.availableChainIds ?? []
        var desired: [ChainAssetKey: (ChainAsset, AccountId)] = [:]
        for chain in chains.values where available.contains(chain.chainId) && !chain.isEthereum {
            guard chainConnectionVisibilityHelper.shouldHaveConnetion(chain, wallet: selectedAccount),
                  let accountId = selectedAccount.fetch(for: chain.accountRequest())?.accountId else { continue }
            for asset in chain.chainAssets {
                desired[asset.uniqueKey(accountId: accountId)] = (asset, accountId)
            }
        }

        for key in Array(subscribedChains.keys) where desired[key] == nil {
            removeSubscription(for: key)
        }
        for (key, value) in desired where subscribedChains[key] == nil {
            let subscription = SubscriptionInfo(token: UUID(), chainAsset: value.0, accountId: value.1)
            subscribedChains[key] = subscription
            launchAttachment(subscription, publishUpdate: false)
        }
    }

    private func launchAttachment(_ subscription: SubscriptionInfo, publishUpdate: Bool) {
        let remote = substrateRemoteSubscriptionService
        let callback: RemoteSubscriptionClosure? = publishUpdate ? { [weak self] result in
            self?.withStateLock {
                guard let self, self.isActive,
                      self.subscribedChains[subscription.key]?.token == subscription.token else { return }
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

    private func removeSubscription(for key: ChainAssetKey) {
        guard let subscription = subscribedChains.removeValue(forKey: key),
              let identifier = subscription.subscriptionId else { return }
        let chainId = subscription.chainAsset.chain.chainId
        substrateRemoteSubscriptionService.detachFromAccountInfo(
            for: identifier, chainAssetKey: key, queue: nil
        ) { [logger] result in
            switch result {
            case .success:
                logger?.info("Detached account subscription for chain \(chainId)")
            case let .failure(error):
                logger?.error("Could not detach account subscription for chain \(chainId): \(error)")
            }
        }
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
            ) { [weak self] result in
                self?.withStateLock {
                    guard let self, self.isActive,
                          self.subscribedChains[key]?.token == replacement.token else { return }
                    switch result {
                    case .success:
                        self.launchAttachment(replacement, publishUpdate: true)
                    case let .failure(error):
                        self.subscribedChains[key] = previous
                        self.logger?.error("Could not refresh account subscription for chain \(chain.chainId): \(error)")
                    }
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
            chainRegistry.chainsSubscribe(self, runningInQueue: chainChangesQueue) { [weak self] changes in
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
