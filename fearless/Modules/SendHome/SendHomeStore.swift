import Foundation
import RobinHood
import SSFModels

protocol SendHomeStoreProtocol: AnyObject {
    /// Called on the main queue with everything the screen shows, or why it could not be read.
    var onUpdate: ((Result<SendHomeSnapshot, Error>) -> Void)? { get set }
    /// Reads everything now and follows changes until `suspend()`.
    func resume()
    func suspend()
}

enum SendHomeStoreError: Error {
    case catalogUnavailable
}

/// Reads the balances the wallet already keeps on the device. It never asks a network: the wallet home does, and
/// this screen follows what that stores.
final class SendHomeStore: SendHomeStoreProtocol {
    var onUpdate: ((Result<SendHomeSnapshot, Error>) -> Void)?

    let type: WalletBalanceListenerType
    private var wallet: MetaAccountModel
    private let chainAssetFetching: ChainAssetFetchingProtocol
    private let accountInfoFetching: AccountInfoFetchingProtocol
    private let contactRepository: AnyDataProviderRepository<Contact>
    private let balanceSubscription: WalletBalanceSubscriptionAdapterProtocol
    private let eventCenter: EventCenterProtocol
    private let operationQueue: OperationQueue
    private let canSend: (ChainModel, MetaAccountModel) -> Bool
    private let userDefaults: UserDefaults
    private let settleTime: TimeInterval

    private var isActive = false
    private var isObserving = false
    /// The newest read; an older one that ends later is dropped.
    private var generation = 0
    private var scheduled: DispatchWorkItem?

    init(
        wallet: MetaAccountModel,
        chainAssetFetching: ChainAssetFetchingProtocol,
        accountInfoFetching: AccountInfoFetchingProtocol,
        contactRepository: AnyDataProviderRepository<Contact>,
        balanceSubscription: WalletBalanceSubscriptionAdapterProtocol,
        eventCenter: EventCenterProtocol,
        operationQueue: OperationQueue,
        canSend: @escaping (ChainModel, MetaAccountModel) -> Bool,
        userDefaults: UserDefaults = .standard,
        settleTime: TimeInterval = 0.4
    ) {
        type = .wallet(wallet: wallet)
        self.wallet = wallet
        self.chainAssetFetching = chainAssetFetching
        self.accountInfoFetching = accountInfoFetching
        self.contactRepository = contactRepository
        self.balanceSubscription = balanceSubscription
        self.eventCenter = eventCenter
        self.operationQueue = operationQueue
        self.canSend = canSend
        self.userDefaults = userDefaults
        self.settleTime = settleTime
    }

    func resume() {
        isActive = true
        if !isObserving {
            isObserving = true
            eventCenter.add(observer: self, dispatchIn: .main)
            balanceSubscription.subscribeWalletBalance(wallet: wallet, listener: self)
        }
        load()
    }

    func suspend() {
        isActive = false
        scheduled?.cancel()
        scheduled = nil
    }

    // MARK: - Private

    /// Balances arrive one network at a time. Wait for a short pause instead of reading the store for each.
    private func scheduleLoad() {
        guard isActive, scheduled == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.scheduled = nil
            self?.load()
        }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settleTime, execute: work)
    }

    private func load() {
        generation += 1
        let request = generation
        let wallet = self.wallet
        chainAssetFetching.fetch(
            shouldUseCache: false,
            filters: [.enabled(wallet: wallet)],
            sortDescriptors: []
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.generation == request else { return }
                switch result {
                case let .success(chainAssets):
                    self.loadBalances(of: chainAssets, wallet: wallet, request: request)
                case let .failure(error):
                    self.onUpdate?(.failure(error))
                case .none:
                    self.onUpdate?(.failure(SendHomeStoreError.catalogUnavailable))
                }
            }
        }
    }

    private func loadBalances(of chainAssets: [ChainAsset], wallet: MetaAccountModel, request: Int) {
        // A network without an account in this wallet has nothing to send.
        let owned = chainAssets.filter { wallet.fetch(for: $0.chain.accountRequest()) != nil }
        let userDefaults = self.userDefaults
        accountInfoFetching.fetch(for: owned, wallet: wallet) { [weak self] stored in
            let accountInfos = Self.accountInfos(
                stored: stored, chainAssets: owned, walletId: wallet.metaId, userDefaults: userDefaults
            )
            DispatchQueue.main.async {
                guard let self, self.generation == request else { return }
                // A contact on a network this wallet does not show or cannot send from could not be paid here.
                let sendable = owned.filter { self.canSend($0.chain, wallet) }
                let chainIds = Set(sendable.map(\.chain.chainId))
                self.loadContacts { saved in
                    guard self.generation == request else { return }
                    let contacts = saved.filter { chainIds.contains($0.chainId) }
                    self.onUpdate?(.success(SendHomeSnapshot(
                        wallet: wallet, chainAssets: sendable,
                        unsendable: owned.filter { !chainIds.contains($0.chain.chainId) },
                        accountInfos: accountInfos, contacts: contacts
                    )))
                }
            }
        }
    }

    /// Contacts are a convenience: when they cannot be read the coins still show.
    private func loadContacts(completion: @escaping ([Contact]) -> Void) {
        let operation = contactRepository.fetchAllOperation(with: RepositoryFetchOptions())
        operation.completionBlock = {
            let contacts = (try? operation.extractNoCancellableResultData()) ?? []
            DispatchQueue.main.async {
                completion(contacts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
            }
        }
        operationQueue.addOperation(operation)
    }

    /// Bitcoin, Solana and Iroha balances are kept apart from the account storage, as last read from their networks.
    static func accountInfos(
        stored: [ChainAsset: AccountInfo?],
        chainAssets: [ChainAsset],
        walletId: MetaAccountId,
        userDefaults: UserDefaults
    ) -> [AssetKey: AccountInfo] {
        var result = [AssetKey: AccountInfo]()
        for (chainAsset, info) in stored {
            result[chainAsset.assetKey] = info
        }
        for (_, members) in Dictionary(grouping: chainAssets, by: \.chain.chainId) {
            guard let chain = members.first?.chain, !ChainAssetListInteractor.keepsBalancesInLocalStorage(chain) else {
                continue
            }
            let lastKnown = RemoteLastKnownBalanceStore.load(chain: chain, walletId: walletId, userDefaults: userDefaults)
            for chainAsset in members {
                result[chainAsset.assetKey] = lastKnown[chainAsset.chainAssetId] ?? nil
            }
        }
        return result
    }
}

// MARK: - Changes

extension SendHomeStore: WalletBalanceSubscriptionListener {
    /// Only a signal: the totals it carries are not what this screen lists.
    func handle(result _: WalletBalancesResult) {
        DispatchQueue.main.async { [weak self] in self?.scheduleLoad() }
    }
}

extension SendHomeStore: EventVisitorProtocol {
    func processMetaAccountChanged(event: MetaAccountModelChangedEvent) {
        guard event.account.metaId == wallet.metaId else { return }
        wallet = event.account
        scheduleLoad()
    }

    func processChainSyncDidComplete(event _: ChainSyncDidComplete) { scheduleLoad() }
    func processPricesUpdated() { scheduleLoad() }
    func processAssetVisibilityPreferenceChanged(event _: AssetVisibilityPreferenceChangedEvent) { scheduleLoad() }
}
