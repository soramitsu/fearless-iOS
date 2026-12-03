import Foundation
import UIKit
import SoraKeystore
import SoraFoundation
import RobinHood
import SSFUtils
import SSFChainRegistry
import SSFNetwork
import SSFStorageQueryKit
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif

protocol ServiceCoordinatorProtocol: ApplicationServiceProtocol {
    func updateOnAccountChange()
}

struct ServiceCoordinatorEnvironment {
    var startRegistry: () -> Void = {
        let registry = ChainRegistryFacade.sharedRegistry
        registry.subscribeToChains()
        registry.syncUp()
    }

    var startLegacyTon: () -> Void = { LegacyTonConnectCoordinator.shared.setup() }
    var stopLegacyTon: () -> Void = { LegacyTonConnectCoordinator.shared.throttle() }
    var provisionAccounts: (MetaAccountModel, UniversalWalletSecret, UniversalWalletFundsProbing) async throws -> MetaAccountModel = {
        try await UniversalWalletAccountProvisioning.enrollingMissingAccounts(in: $0, root: $1, probe: $2)
    }

    var launchProvisioning: (@escaping @Sendable() async -> Void) -> Void = { operation in
        Task.detached(priority: .utility, operation: operation)
    }
}

final class ServiceCoordinator {
    private let environment: ServiceCoordinatorEnvironment
    private let walletSettings: SelectedWalletSettings
    private let accountInfoService: AccountInfoUpdatingServiceProtocol
    private let githubPhishingService: ApplicationServiceProtocol
    private let scamSyncService: ScamSyncServiceProtocol
    private let polkaswapSettingsService: PolkaswapSettingsSyncServiceProtocol
    private let walletConnect: WalletConnectService
    private let walletAssetsObserver: WalletAssetsObserver
    private let pricesService: PricesServiceProtocol
    private let appOwnedMnemonicProvider: UniversalWalletRootMnemonicProviding
    private let universalWalletFundsProbe: () -> UniversalWalletFundsProbing
    private let descriptorBackfill: BitcoinAccountDescriptorBackfill
    private let authorizedUnlock: WalletAuthorizedUnlock
    private let allWallets: () async -> [MetaAccountModel]
    private let notificationCenter: NotificationCenter
    private let descriptorBackfillLock = NSLock()
    private var isBackfillingDescriptors = false
    private let appOwnedProvisioningLock = NSLock()
    private var appOwnedProvisioningWalletIds = Set<MetaAccountId>()
    private var appOwnedProvisioningObservers: [NSObjectProtocol] = []

    init(
        walletSettings: SelectedWalletSettings,
        accountInfoService: AccountInfoUpdatingServiceProtocol,
        githubPhishingService: ApplicationServiceProtocol,
        scamSyncService: ScamSyncServiceProtocol,
        polkaswapSettingsService: PolkaswapSettingsSyncServiceProtocol,
        walletConnect: WalletConnectService,
        walletAssetsObserver: WalletAssetsObserver,
        pricesService: PricesServiceProtocol,
        bitcoinMnemonicProvider: UniversalWalletRootMnemonicProviding = KeychainUniversalWalletMnemonicProvider(),
        universalWalletFundsProbe: @escaping () -> UniversalWalletFundsProbing = {
            UniversalWalletRemoteFundsProbe.makeDefault()
        },
        descriptorBackfill: BitcoinAccountDescriptorBackfill = BitcoinAccountDescriptorBackfill(),
        authorizedUnlock: WalletAuthorizedUnlock = .shared,
        allWallets: @escaping () async -> [MetaAccountModel] = ServiceCoordinator.storedWallets,
        notificationCenter: NotificationCenter = .default,
        environment: ServiceCoordinatorEnvironment = .init()
    ) {
        self.environment = environment
        self.walletSettings = walletSettings
        self.accountInfoService = accountInfoService
        self.githubPhishingService = githubPhishingService
        self.scamSyncService = scamSyncService
        self.polkaswapSettingsService = polkaswapSettingsService
        self.walletConnect = walletConnect
        self.walletAssetsObserver = walletAssetsObserver
        self.pricesService = pricesService
        appOwnedMnemonicProvider = bitcoinMnemonicProvider
        self.universalWalletFundsProbe = universalWalletFundsProbe
        self.descriptorBackfill = descriptorBackfill
        self.authorizedUnlock = authorizedUnlock
        self.allWallets = allWallets
        self.notificationCenter = notificationCenter
    }

    deinit {
        removeAppOwnedProvisioningObservers()
    }
}

extension ServiceCoordinator: ServiceCoordinatorProtocol {
    func updateOnAccountChange() {
        if let seletedMetaAccount = walletSettings.value {
            accountInfoService.update(selectedMetaAccount: seletedMetaAccount)
            walletAssetsObserver.update(wallet: seletedMetaAccount)
            provisionAppOwnedAccountsIfNeeded(for: seletedMetaAccount)
        }
    }

    func setup() {
        environment.startRegistry()

        githubPhishingService.setup()
        accountInfoService.setup()
        scamSyncService.syncUp()
        polkaswapSettingsService.syncUp()
        walletConnect.setup()
        environment.startLegacyTon()
        IrohaConnectCoordinator.shared.setup()
        walletAssetsObserver.setup()
        pricesService.setup()
        observeAppOwnedProvisioningRetryEvents()

        if let selectedMetaAccount = walletSettings.value {
            provisionAppOwnedAccountsIfNeeded(for: selectedMetaAccount)
        }
        backfillDescriptorsOfAllWallets()
    }

    func throttle() {
        githubPhishingService.throttle()
        accountInfoService.throttle()
        walletConnect.throttle()
        environment.stopLegacyTon()
        IrohaConnectCoordinator.shared.throttle()
        walletAssetsObserver.throttle()
        removeAppOwnedProvisioningObservers()
    }
}

private extension ServiceCoordinator {
    func observeAppOwnedProvisioningRetryEvents() {
        guard appOwnedProvisioningObservers.isEmpty else {
            return
        }

        let retry: (Notification) -> Void = { [weak self] notification in
            guard let self else {
                return
            }
            if notification.name == .walletAuthorizedUnlock {
                self.backfillDescriptorsOfAllWallets()
            }
            guard let wallet = self.walletSettings.value else {
                return
            }
            self.provisionAppOwnedAccountsIfNeeded(for: wallet)
        }
        appOwnedProvisioningObservers = [
            notificationCenter.addObserver(
                forName: .walletAuthorizedUnlock,
                object: nil,
                queue: .main,
                using: retry
            ),
            notificationCenter.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                object: nil,
                queue: .main,
                using: retry
            ),
            notificationCenter.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main,
                using: retry
            )
        ]
    }

    func removeAppOwnedProvisioningObservers() {
        appOwnedProvisioningObservers.forEach { notificationCenter.removeObserver($0) }
        appOwnedProvisioningObservers.removeAll()
    }

    /// Fills networks a wallet from an earlier release lacks and makes its Bitcoin descriptors.
    /// Both need the wallet's secret, so the public account rows are checked first and the secret
    /// is read only when something is missing and the user has just unlocked the app. Otherwise
    /// the work waits for the next unlock; nothing here reads a secret on a refresh or foreground.
    func provisionAppOwnedAccountsIfNeeded(for wallet: MetaAccountModel) {
        // A wallet without a Substrate root has no app-owned phrase to provision from.
        let needsProvisioning = wallet.substrateAccountId != nil
            && !UniversalWalletAccountProvisioning.missingSlots(in: wallet).isEmpty
        let needsDescriptors = !descriptorBackfill.missingSlots(in: wallet).isEmpty
        guard needsProvisioning || needsDescriptors, authorizedUnlock.isWindowOpen else {
            return
        }

        appOwnedProvisioningLock.lock()
        let shouldProvision = appOwnedProvisioningWalletIds.insert(wallet.metaId).inserted
        appOwnedProvisioningLock.unlock()
        guard shouldProvision else {
            return
        }

        environment.launchProvisioning { [self] in
            do {
                // The window is checked again at each read: the queue or a network check may have
                // taken it past its end.
                guard authorizedUnlock.isWindowOpen else {
                    finishAppOwnedProvisioning(for: wallet.metaId)
                    return
                }
                guard needsProvisioning,
                      let root = try WalletSecretAuthorization.withoutPrompt({
                          try appOwnedMnemonicProvider.rootSecret(for: wallet)
                      }) else {
                    backfillDescriptorsAndRefresh(wallet)
                    finishAppOwnedProvisioning(for: wallet.metaId)
                    return
                }

                let updatedWallet = try await environment.provisionAccounts(wallet, root, universalWalletFundsProbe())
                guard updatedWallet != wallet else {
                    backfillDescriptorsAndRefresh(wallet)
                    finishAppOwnedProvisioning(for: wallet.metaId)
                    return
                }
                let accepted = walletSettings.save(
                    value: updatedWallet,
                    ifCurrentValueSatisfies: { $0 == wallet },
                    runningCompletionIn: .main
                ) { [weak self] result in
                    guard let self else {
                        return
                    }

                    self.finishAppOwnedProvisioning(for: wallet.metaId)
                    switch result {
                    case let .success(savedWallet):
                        guard self.walletSettings.value == savedWallet else {
                            return
                        }
                        self.accountInfoService.update(selectedMetaAccount: savedWallet)
                        self.walletAssetsObserver.update(wallet: savedWallet)
                        EventCenter.shared.notify(
                            with: MetaAccountModelChangedEvent(account: savedWallet)
                        )
                    case let .failure(error):
                        Logger.shared.error(
                            "App-owned account provisioning failed: \(error.localizedDescription)"
                        )
                    }
                }
                if !accepted {
                    finishAppOwnedProvisioning(for: wallet.metaId)
                }
            } catch {
                finishAppOwnedProvisioning(for: wallet.metaId)
                Logger.shared.error(
                    "App-owned account provisioning failed: \(error.localizedDescription)"
                )
            }
        }
    }

    /// Makes the wallet's missing Bitcoin descriptors while the window is still open, and has the
    /// selected wallet's balances read again with them.
    func backfillDescriptorsAndRefresh(_ wallet: MetaAccountModel) {
        guard authorizedUnlock.isWindowOpen, descriptorBackfill.backfill(wallet) > 0 else {
            return
        }
        Task { @MainActor [weak self] in
            await BitcoinWalletBalanceCache.shared.invalidate(walletId: wallet.metaId)
            // The portfolio scans Bitcoin again, now over every address.
            NotificationCenter.default.post(
                name: .bitcoinAccountDescriptorsSaved,
                object: nil,
                userInfo: ["walletId": wallet.metaId]
            )
            guard let self, let selected = self.walletSettings.value, selected.metaId == wallet.metaId else {
                return
            }
            self.accountInfoService.update(selectedMetaAccount: selected)
        }
    }

    /// Every wallet's balance is refreshed from public data, the wallets not selected too, so
    /// each one's missing Bitcoin descriptors are made right after an unlock.
    func backfillDescriptorsOfAllWallets() {
        guard authorizedUnlock.isWindowOpen else {
            return
        }
        descriptorBackfillLock.lock()
        guard !isBackfillingDescriptors else {
            descriptorBackfillLock.unlock()
            return
        }
        isBackfillingDescriptors = true
        descriptorBackfillLock.unlock()

        Task.detached(priority: .utility) { [self] in
            for wallet in await allWallets() where !descriptorBackfill.missingSlots(in: wallet).isEmpty {
                guard authorizedUnlock.isWindowOpen else {
                    break
                }
                backfillDescriptorsAndRefresh(wallet)
            }
            descriptorBackfillLock.lock()
            isBackfillingDescriptors = false
            descriptorBackfillLock.unlock()
        }
    }

    func finishAppOwnedProvisioning(for walletId: MetaAccountId) {
        appOwnedProvisioningLock.lock()
        appOwnedProvisioningWalletIds.remove(walletId)
        appOwnedProvisioningLock.unlock()
    }
}

extension ServiceCoordinator {
    static func storedWallets() async -> [MetaAccountModel] {
        let repository = AccountRepositoryFactory(storageFacade: UserDataStorageFacade.shared)
            .createMetaAccountRepository(for: nil, sortDescriptors: [])
        return (try? await repository.fetchAllAsync()) ?? []
    }

    static func createDefault(
        with selectedMetaAccount: MetaAccountModel,
        walletConnect: WalletConnectService
    ) -> ServiceCoordinatorProtocol {
        let githubPhishingAPIService = GitHubPhishingServiceFactory.createService()
        let scamSyncService = ScamSyncServiceFactory.createService()
        let polkaswapSettingsService = PolkaswapSettingsFactory.createService()

        let chainRegistry = ChainRegistryFacade.sharedRegistry
        let repository = SubstrateRepositoryFactory(storageFacade: UserDataStorageFacade.shared).createAccountInfoStorageItemRepository()
        let logger = Logger.shared
        let walletSettings = SelectedWalletSettings.shared

        let walletRemoteSubscription = WalletRemoteSubscriptionService(
            chainRegistry: chainRegistry,
            repository: repository,
            operationManager: OperationManagerFacade.sharedManager,
            logger: logger
        )

        let ethereumBalanceRepositoryWrapper = BalanceRepositoryCacheWrapper(
            logger: logger,
            repository: repository,
            operationManager: OperationManagerFacade.sharedManager
        )

        let ethereumWalletRemoteSubscription = EthereumWalletRemoteSubscriptionService(
            chainRegistry: chainRegistry,
            logger: logger,
            repository: repository,
            operationManager: OperationManagerFacade.sharedManager,
            repositoryWrapper: ethereumBalanceRepositoryWrapper
        )

        let tonBalanceRepositoryWrapper = BalanceRepositoryCacheWrapper(
            logger: logger,
            repository: repository,
            operationManager: OperationManagerFacade.sharedManager
        )

        let tonChainRepository = ChainRepositoryFactory().createAsyncRepository()
        let tonJettonInjector = TonJettonInjectorImpl(
            chainModelRepository: AsyncAnyRepository(tonChainRepository),
            eventCenter: EventCenter.shared,
            logger: logger
        )
        let dynamicAssetCatalogInjector = DynamicAssetCatalogInjectorImpl(
            chainModelRepository: AsyncAnyRepository(tonChainRepository),
            eventCenter: EventCenter.shared,
            logger: logger
        )

        let tonRemoteBalanceFetching = TonRemoteBalanceFetchingImpl(
            chainRegistry: chainRegistry,
            repositoryWrapper: tonBalanceRepositoryWrapper,
            jettonInjector: tonJettonInjector
        )

        let accountInfoService = AccountInfoUpdatingService(
            selectedAccount: selectedMetaAccount,
            chainRegistry: chainRegistry,
            remoteSubscriptionService: walletRemoteSubscription,
            ethereumRemoteSubscriptionService: ethereumWalletRemoteSubscription,
            logger: logger,
            eventCenter: EventCenter.shared
        )

        let ethereumRemoteBalanceFetching = EthereumRemoteBalanceFetching(
            chainRegistry: chainRegistry,
            repositoryWrapper: ethereumBalanceRepositoryWrapper
        )

        let storagePerformer = SSFStorageQueryKit.StorageRequestPerformerDefault(
            chainRegistry: chainRegistry
        )

        let accountInfoRemote = AccountInfoRemoteServiceDefault(
            ethereumRemoteBalanceFetching: ethereumRemoteBalanceFetching,
            tonRemoteBalanceFetching: tonRemoteBalanceFetching,
            bitcoinBalanceSync: BitcoinBalanceSync(discovery: BitcoinReceiveDiscovery(client: BitcoinFailoverIndexerClient())),
            solanaBalanceSync: SolanaRpcBalanceSync.mainnet,
            dynamicAssetCatalogInjector: dynamicAssetCatalogInjector,
            storagePerformer: storagePerformer
        )

        let walletAssetsObserver = WalletAssetsObserverImpl(
            wallet: selectedMetaAccount,
            chainRegistry: chainRegistry,
            assetDiscoveryService: AssetDiscoveryServiceAdapter(accountInfoRemote: accountInfoRemote),
            eventCenter: EventCenter.shared,
            logger: logger,
            userDefaultsStorage: SettingsManager.shared
        )

        return ServiceCoordinator(
            walletSettings: walletSettings,
            accountInfoService: accountInfoService,
            githubPhishingService: githubPhishingAPIService,
            scamSyncService: scamSyncService,
            polkaswapSettingsService: polkaswapSettingsService,
            walletConnect: walletConnect,
            walletAssetsObserver: walletAssetsObserver,
            pricesService: PricesService.shared
        )
    }

    private static func createPackageChainRegistry() -> SSFChainRegistry.ChainRegistryProtocol {
        // Use app's default registry which conforms to SSFChainRegistry.ChainRegistryProtocol
        ChainRegistryFactory.createDefaultRegistry()
    }
}
