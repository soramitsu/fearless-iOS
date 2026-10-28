import UIKit
import RobinHood
import BigInt
import SSFUtils
import SoraKeystore
import SSFModels

final class ChainAccountInteractor {
    enum Constants {
        static let remoteFetchTimerTimeInterval: TimeInterval = 30
    }

    weak var presenter: ChainAccountInteractorOutputProtocol?
    var chainAsset: ChainAsset
    var availableChainAssets: [ChainAsset] = []

    private var wallet: MetaAccountModel
    private let operationManager: OperationManagerProtocol
    private let eventCenter: EventCenterProtocol
    private let repository: AnyDataProviderRepository<MetaAccountModel>
    private let availableExportOptionsProvider: AvailableExportOptionsProviderProtocol
    private let chainAssetFetching: ChainAssetFetchingProtocol
    private let storageRequestFactory: StorageRequestFactoryProtocol
    private let walletBalanceSubscriptionAdapter: WalletBalanceSubscriptionAdapterProtocol
    private let dependencyContainer: BalanceInfoDependencyPreparing
    private var currentDependencies: BalanceInfoDependencies?
    private let ethRemoteBalanceFetching: EthereumRemoteBalanceFetching
    private let chainRegistry: ChainRegistryProtocol
    private let accountInfoRemoteService: AccountInfoRemoteService

    private var remoteFetchTimer: Timer?
    private var hasLegacyCrowdloan = false
    private var dataRequestId = UUID()
    private var catalogRequestId = UUID()
    private var balanceListener: WalletBalanceSubscriptionListener?

    init(
        wallet: MetaAccountModel,
        chainAsset: ChainAsset,
        operationManager: OperationManagerProtocol,
        eventCenter: EventCenterProtocol,
        repository: AnyDataProviderRepository<MetaAccountModel>,
        availableExportOptionsProvider: AvailableExportOptionsProviderProtocol,
        chainAssetFetching: ChainAssetFetchingProtocol,
        storageRequestFactory: StorageRequestFactoryProtocol,
        walletBalanceSubscriptionAdapter: WalletBalanceSubscriptionAdapterProtocol,
        ethRemoteBalanceFetching: EthereumRemoteBalanceFetching,
        chainRegistry: ChainRegistryProtocol,
        accountInfoRemoteService: AccountInfoRemoteService,
        dependencyContainer: BalanceInfoDependencyPreparing = BalanceInfoDepencyContainer()
    ) {
        self.wallet = wallet
        self.chainAsset = chainAsset
        self.operationManager = operationManager
        self.eventCenter = eventCenter
        self.repository = repository
        self.availableExportOptionsProvider = availableExportOptionsProvider
        self.chainAssetFetching = chainAssetFetching
        self.storageRequestFactory = storageRequestFactory
        self.walletBalanceSubscriptionAdapter = walletBalanceSubscriptionAdapter
        self.ethRemoteBalanceFetching = ethRemoteBalanceFetching
        self.chainRegistry = chainRegistry
        self.accountInfoRemoteService = accountInfoRemoteService
        self.dependencyContainer = dependencyContainer
    }

    deinit {
        remoteFetchTimer?.invalidate()
        if let balanceListener {
            walletBalanceSubscriptionAdapter.unsubscribe(listener: balanceListener)
        }
    }

    private func getAvailableChainAssets() {
        let requestId = UUID()
        catalogRequestId = requestId
        let requestedWallet = wallet
        let requestedChainAsset = chainAsset
        chainAssetFetching.fetch(
            shouldUseCache: true,
            filters: [.enabledChains, .enabled(wallet: requestedWallet)],
            sortDescriptors: []
        ) { [weak self] result in
            let deliver = { [weak self] in
                guard let self, self.catalogRequestId == requestId else { return }
                switch result {
                case let .success(availableChainAssets):
                    self.availableChainAssets = CuratedAssetRelationshipResolver.relatedChainAssets(
                        to: requestedChainAsset,
                        among: availableChainAssets
                    )
                default:
                    self.availableChainAssets = []
                }
                self.presenter?.didReceive(availableChainAssets: self.availableChainAssets)
            }
            if Thread.isMainThread {
                deliver()
            } else {
                DispatchQueue.main.async(execute: deliver)
            }
        }
    }

    private func deliverData(for requestId: UUID, _ body: @escaping (ChainAccountInteractor) -> Void) {
        let deliver = { [weak self] in
            guard let self, self.dataRequestId == requestId else { return }
            body(self)
        }
        if Thread.isMainThread {
            deliver()
        } else {
            DispatchQueue.main.async(execute: deliver)
        }
    }

    private func beginDataRequest() -> UUID {
        dataRequestId = UUID()
        catalogRequestId = UUID()
        availableChainAssets = []
        if let balanceListener {
            walletBalanceSubscriptionAdapter.unsubscribe(listener: balanceListener)
            self.balanceListener = nil
        }
        currentDependencies = nil
        hasLegacyCrowdloan = false
        remoteFetchTimer?.invalidate()
        remoteFetchTimer = nil
        return dataRequestId
    }

    private func fetchChainAssetBasedData(requestId: UUID) {
        guard dataRequestId == requestId else { return }
        let requestedWallet = wallet
        let requestedChainAsset = chainAsset
        if UniversalWalletChainAccountSupport.isUniversalWalletChain(requestedChainAsset.chain.chainId) {
            fetchUniversalChainAssetData(wallet: requestedWallet, chainAsset: requestedChainAsset, requestId: requestId)
            return
        }

        guard let dependencies = dependencyContainer.prepareDepencies(chainAsset: requestedChainAsset) else { return }
        currentDependencies = dependencies
        fetchBalanceLocks(wallet: requestedWallet, chainAsset: requestedChainAsset, requestId: requestId)
        guard dataRequestId == requestId else { return }
        fetchMinimalBalance(
            using: dependencies.existentialDepositService,
            chainAsset: requestedChainAsset,
            requestId: requestId
        )
        guard dataRequestId == requestId else { return }

        if let accountId = requestedWallet.fetch(for: requestedChainAsset.chain.accountRequest())?.accountId {
            dependencies.accountInfoFetching
                .fetch(for: requestedChainAsset, accountId: accountId) { [weak self] asset, info in
                    guard asset.chainAssetId == requestedChainAsset.chainAssetId else { return }
                    self?.deliverData(for: requestId) { owner in
                        owner.presenter?.didReceive(accountInfo: info, for: requestedChainAsset, accountId: accountId)
                        guard owner.dataRequestId == requestId else { return }
                        let listener = ChainAccountBalanceListener(
                            type: .chainAsset(wallet: requestedWallet, chainAsset: requestedChainAsset)
                        ) { [weak owner] result in
                            owner?.deliverData(for: requestId) { $0.presenter?.didReceiveWalletBalancesResult(result) }
                        }
                        if let previous = owner.balanceListener {
                            owner.walletBalanceSubscriptionAdapter.unsubscribe(listener: previous)
                        }
                        owner.balanceListener = listener
                        owner.walletBalanceSubscriptionAdapter.subscribeChainAssetBalance(
                            wallet: requestedWallet, chainAsset: requestedChainAsset, listener: listener
                        )
                    }
                }
        }
    }

    private func fetchUniversalChainAssetData(wallet: MetaAccountModel, chainAsset: ChainAsset, requestId: UUID) {
        guard let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else { return }
        deliverData(for: requestId) { $0.presenter?.didReceiveBalanceLocks(.zero) }
        deliverData(for: requestId) { $0.presenter?.didReceiveAssetFrozen(.zero) }
        deliverData(for: requestId) { $0.presenter?.didReceiveMinimumBalance(result: .success(.zero)) }
        guard dataRequestId == requestId else { return }
        let remoteService = accountInfoRemoteService
        Task { [weak self] in
            do {
                let accountInfo = try await remoteService.fetchAccountInfo(for: chainAsset, wallet: wallet)
                self?.deliverData(for: requestId) {
                    $0.presenter?.didReceive(accountInfo: accountInfo, for: chainAsset, accountId: accountId)
                }
            } catch {
                self?.deliverData(for: requestId) {
                    $0.presenter?.didReceive(accountInfo: nil, for: chainAsset, accountId: accountId)
                }
            }
        }
    }

    private func fetchBalanceLocks(wallet: MetaAccountModel, chainAsset: ChainAsset, requestId: UUID) {
        guard let balanceLocksFetcher = currentDependencies?.balanceLocksFetcher,
              let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
            deliverData(for: requestId) {
                $0.presenter?.didReceiveBalanceLocksError(ChainRegistryError.runtimeMetadaUnavailable)
            }
            deliverData(for: requestId) {
                $0.presenter?.didReceiveAssetFrozenError(ChainRegistryError.runtimeMetadaUnavailable)
            }
            return
        }
        Task { [weak self] in
            do {
                let totalLocks = try await balanceLocksFetcher.fetchTotalLocks(
                    for: accountId, currencyId: chainAsset.currencyId
                )
                self?.deliverData(for: requestId) { $0.presenter?.didReceiveBalanceLocks(totalLocks) }
            } catch {
                self?.deliverData(for: requestId) { $0.presenter?.didReceiveBalanceLocksError(error) }
            }
            do {
                let assetLocks = try await balanceLocksFetcher.fetchAssetLocks(
                    for: accountId, currencyId: chainAsset.currencyId
                )
                self?.deliverData(for: requestId) { $0.presenter?.didReceiveAssetFrozen(assetLocks) }
            } catch {
                self?.deliverData(for: requestId) { $0.presenter?.didReceiveAssetFrozenError(error) }
            }
            if chainAsset.chain.isRelaychain, chainAsset.isUtility {
                let legacyLock = (try? await balanceLocksFetcher.fetchCrowdloanLocks(for: accountId)) ?? .zero
                self?.deliverData(for: requestId) { $0.hasLegacyCrowdloan = legacyLock > .zero }
            }
        }
    }

    private func fetchMinimalBalance(
        using service: ExistentialDepositServiceProtocol,
        chainAsset: ChainAsset,
        requestId: UUID
    ) {
        service.fetchExistentialDeposit(chainAsset: chainAsset) { [weak self] result in
            self?.deliverData(for: requestId) { $0.presenter?.didReceiveMinimumBalance(result: result) }
        }
    }
}

extension ChainAccountInteractor: ChainAccountInteractorInputProtocol {
    func setup() {
        eventCenter.add(observer: self, dispatchIn: .main)
        let requestId = beginDataRequest()
        getAvailableChainAssets()
        fetchChainAssetBasedData(requestId: requestId)
        guard dataRequestId == requestId else { return }
        updateData()
    }

    func getAvailableExportOptions(for address: String) {
        if UniversalWalletChainAccountSupport.isUniversalWalletChain(
            chainAsset.chain.chainId
        ) {
            presenter?.didReceiveExportOptions(options: [])
            return
        }

        fetchChainAccountFor(
            meta: wallet,
            chain: chainAsset.chain,
            address: address
        ) { [weak self] result in
            switch result {
            case let .success(chainResponse):
                guard let self = self, let response = chainResponse else {
                    self?.presenter?.didReceiveExportOptions(options: [.keystore])
                    return
                }
                let accountId = response.isChainAccount ? response.accountId : nil
                let options = self.availableExportOptionsProvider
                    .getAvailableExportOptions(
                        for: self.wallet,
                        accountId: accountId,
                        isEthereum: response.isEthereumBased
                    )
                self.presenter?.didReceiveExportOptions(options: options)
            default:
                self?.presenter?.didReceiveExportOptions(options: [.keystore])
            }
        }
    }

    func update(chain: ChainModel) {
        if let newChainAsset = availableChainAssets.first(where: { $0.chain.chainId == chain.chainId }) {
            let requestId = beginDataRequest()
            chainAsset = newChainAsset
            presenter?.didUpdate(chainAsset: chainAsset)
            guard dataRequestId == requestId else { return }
            getAvailableChainAssets()
            fetchChainAssetBasedData(requestId: requestId)
        } else {
            assertionFailure("Unable to select this chain")
        }
    }

    func updateData() {
        guard
            remoteFetchTimer == nil,
            let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId,
            chainAsset.chain.isEthereum
        else {
            return
        }

        remoteFetchTimer = Timer.scheduledTimer(
            withTimeInterval: Constants.remoteFetchTimerTimeInterval,
            repeats: false,
            block: { [weak self] timer in
                timer.invalidate()
                self?.remoteFetchTimer = nil
            }
        )
        ethRemoteBalanceFetching.fetch(for: chainAsset, accountId: accountId, completionBlock: { _, _ in })
    }

    func checkIsClaimAvailable() -> Bool {
        guard hasLegacyCrowdloan,
              let runtimeService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId)
        else {
            return false
        }
        let substrateCallFactory = SubstrateCallFactoryDefault(runtimeService: runtimeService)
        return (try? substrateCallFactory.vestingClaim()) != nil
    }
}

extension ChainAccountInteractor: EventVisitorProtocol {
    func processChainsUpdated(event: ChainsUpdatedEvent) {
        if let updated = event.updatedChains.first(where: { [weak self] updatedChain in
            guard let self = self else { return false }
            return updatedChain.chainId == self.chainAsset.chain.chainId
        }) {
            let requestId = beginDataRequest()
            chainAsset = ChainAsset(chain: updated, asset: chainAsset.asset)
            getAvailableChainAssets()
            fetchChainAssetBasedData(requestId: requestId)
        }
    }

    func processSelectedAccountChanged(event: SelectedAccountChanged) {
        let requestId = beginDataRequest()
        wallet = event.account
        presenter?.didReceiveWallet(wallet: event.account)
        guard dataRequestId == requestId else { return }
        getAvailableChainAssets()
        fetchChainAssetBasedData(requestId: requestId)
    }
}

extension ChainAccountInteractor: AccountFetching {}

private final class ChainAccountBalanceListener: WalletBalanceSubscriptionListener {
    let type: WalletBalanceListenerType
    private let receive: (WalletBalancesResult) -> Void

    init(type: WalletBalanceListenerType, receive: @escaping (WalletBalancesResult) -> Void) {
        self.type = type
        self.receive = receive
    }

    func handle(result: WalletBalancesResult) {
        receive(result)
    }
}
