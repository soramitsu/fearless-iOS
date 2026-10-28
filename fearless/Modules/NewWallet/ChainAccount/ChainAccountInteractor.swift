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

    private func getAvailableChainAssets() {
        chainAssetFetching.fetch(
            shouldUseCache: true,
            filters: [
                .enabledChains,
                .enabled(wallet: wallet)
            ],
            sortDescriptors: []
        ) { [weak self] result in
            guard let strongSelf = self else {
                return
            }

            switch result {
            case let .success(availableChainAssets):
                strongSelf.availableChainAssets = CuratedAssetRelationshipResolver.relatedChainAssets(
                    to: strongSelf.chainAsset,
                    among: availableChainAssets
                )
            default:
                strongSelf.availableChainAssets = []
            }

            strongSelf.presenter?.didReceive(availableChainAssets: strongSelf.availableChainAssets)
        }
    }

    private func fetchChainAssetBasedData() {
        if UniversalWalletChainAccountSupport.isUniversalWalletChain(
            chainAsset.chain.chainId
        ) {
            fetchUniversalChainAssetData()
            return
        }

        guard let dependencies = dependencyContainer.prepareDepencies(chainAsset: chainAsset) else {
            return
        }

        currentDependencies = dependencies

        fetchBalanceLocks()
        fetchMinimalBalance(using: dependencies.existentialDepositService)

        if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            dependencies.accountInfoFetching
                .fetch(for: chainAsset, accountId: accountId) { [weak self] chainAsset, accountInfo in
                    guard let strongSelf = self else {
                        return
                    }

                    strongSelf.presenter?.didReceive(accountInfo: accountInfo, for: chainAsset, accountId: accountId)

                    strongSelf.walletBalanceSubscriptionAdapter.subscribeChainAssetBalance(
                        wallet: strongSelf.wallet,
                        chainAsset: chainAsset,
                        listener: strongSelf
                    )
                }
        }
    }

    private func fetchUniversalChainAssetData() {
        guard let accountId = wallet.fetch(
            for: chainAsset.chain.accountRequest()
        )?.accountId else {
            return
        }

        presenter?.didReceiveBalanceLocks(.zero)
        presenter?.didReceiveAssetFrozen(.zero)
        presenter?.didReceiveMinimumBalance(result: .success(.zero))

        let requestedChainAsset = chainAsset
        let requestedWallet = wallet
        Task { [weak self] in
            guard let self else {
                return
            }

            do {
                let accountInfo = try await accountInfoRemoteService.fetchAccountInfo(
                    for: requestedChainAsset,
                    wallet: requestedWallet
                )
                await MainActor.run {
                    guard
                        self.wallet.metaId == requestedWallet.metaId,
                        self.chainAsset.chainAssetId == requestedChainAsset.chainAssetId
                    else {
                        return
                    }
                    self.presenter?.didReceive(
                        accountInfo: accountInfo,
                        for: requestedChainAsset,
                        accountId: accountId
                    )
                }
            } catch {
                await MainActor.run {
                    guard
                        self.wallet.metaId == requestedWallet.metaId,
                        self.chainAsset.chainAssetId == requestedChainAsset.chainAssetId
                    else {
                        return
                    }
                    self.presenter?.didReceive(
                        accountInfo: nil,
                        for: requestedChainAsset,
                        accountId: accountId
                    )
                }
            }
        }
    }

    private func fetchBalanceLocks() {
        guard
            let balanceLocksFetcher = currentDependencies?.balanceLocksFetcher,
            let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId
        else {
            presenter?.didReceiveBalanceLocksError(ChainRegistryError.runtimeMetadaUnavailable)
            presenter?.didReceiveAssetFrozenError(ChainRegistryError.runtimeMetadaUnavailable)

            return
        }

        Task {
            do {
                let totalLocks = try await balanceLocksFetcher.fetchTotalLocks(
                    for: accountId,
                    currencyId: chainAsset.currencyId
                )
                await MainActor.run(body: {
                    presenter?.didReceiveBalanceLocks(totalLocks)
                })
            } catch {
                await MainActor.run(body: {
                    self.presenter?.didReceiveBalanceLocksError(error)
                })
            }

            do {
                let assetLocks = try await balanceLocksFetcher.fetchAssetLocks(
                    for: accountId,
                    currencyId: chainAsset.currencyId
                )
                await MainActor.run(body: {
                    presenter?.didReceiveAssetFrozen(assetLocks)
                })
            } catch {
                await MainActor.run(body: {
                    self.presenter?.didReceiveAssetFrozenError(error)
                })
            }

            if self.chainAsset.chain.isRelaychain, self.chainAsset.isUtility {
                let legacyLock = (try? await balanceLocksFetcher.fetchCrowdloanLocks(for: accountId)) ?? .zero
                await MainActor.run {
                    self.hasLegacyCrowdloan = legacyLock > .zero
                }
            } else {
                await MainActor.run {
                    self.hasLegacyCrowdloan = false
                }
            }
        }
    }

    private func fetchMinimalBalance(using service: ExistentialDepositServiceProtocol) {
        service.fetchExistentialDeposit(
            chainAsset: chainAsset
        ) { [weak self] result in
            self?.presenter?.didReceiveMinimumBalance(result: result)
        }
    }
}

extension ChainAccountInteractor: ChainAccountInteractorInputProtocol {
    func setup() {
        eventCenter.add(observer: self, dispatchIn: .main)
        getAvailableChainAssets()
        fetchChainAssetBasedData()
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
            chainAsset = newChainAsset
            presenter?.didUpdate(chainAsset: chainAsset)

            fetchChainAssetBasedData()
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
            chainAsset = ChainAsset(chain: updated, asset: chainAsset.asset)

            fetchChainAssetBasedData()
        }
    }

    func processSelectedAccountChanged(event: SelectedAccountChanged) {
        wallet = event.account
        fetchChainAssetBasedData()
        presenter?.didReceiveWallet(wallet: event.account)
    }
}

extension ChainAccountInteractor: AccountFetching {}

extension ChainAccountInteractor: WalletBalanceSubscriptionListener {
    var type: WalletBalanceListenerType {
        .chainAsset(wallet: wallet, chainAsset: chainAsset)
    }

    func handle(result: WalletBalancesResult) {
        presenter?.didReceiveWalletBalancesResult(result)
    }
}
