import UIKit
import SoraFoundation
import RobinHood
import SoraKeystore
import SSFChainRegistry
import SSFStorageQueryKit

enum ChainAssetListAssembly {
    static func configureModule(
        wallet: MetaAccountModel,
        keyboardAdoptable: Bool,
        showsDiscovery: Bool = true
    ) -> ChainAssetListModuleCreationResult? {
        let localizationManager = LocalizationManager.shared
        let substrateRepositoryFactory = SubstrateRepositoryFactory(
            storageFacade: UserDataStorageFacade.shared
        )

        let accountRepositoryFactory = AccountRepositoryFactory(storageFacade: UserDataStorageFacade.shared)
        let accountRepository = accountRepositoryFactory.createMetaAccountRepository(for: nil, sortDescriptors: [])
        let accountInfoRepository = substrateRepositoryFactory.createAccountInfoStorageItemRepository()
        let chainRegistry = ChainRegistryFacade.sharedRegistry
        let accountInfoFetching = AccountInfoFetching(
            accountInfoRepository: accountInfoRepository,
            chainRegistry: ChainRegistryFacade.sharedRegistry,
            operationQueue: OperationQueue()
        )

        let dependencyContainer = ChainAssetListDependencyContainer()

        let ethereumBalanceRepositoryCacheWrapper = BalanceRepositoryCacheWrapper(
            logger: Logger.shared,
            repository: accountInfoRepository,
            operationManager: OperationManagerFacade.sharedManager
        )
        let ethereumRemoteBalanceFetching = EthereumRemoteBalanceFetching(
            chainRegistry: chainRegistry,
            repositoryWrapper: ethereumBalanceRepositoryCacheWrapper
        )
        let chainRepository = ChainRepositoryFactory().createRepository(
            for: NSPredicate.enabledCHain(),
            sortDescriptors: [NSSortDescriptor.chainsByAddressPrefix]
        )
        let chainAssetFetching = ChainAssetsFetching(
            chainRepository: AnyDataProviderRepository(chainRepository),
            operationQueue: OperationManagerFacade.sharedDefaultQueue
        )
        let missingAccountHelper = MissingAccountFetcher(
            chainRepository: AnyDataProviderRepository(chainRepository),
            operationQueue: OperationManagerFacade.sharedDefaultQueue
        )
        let accountInfoFetcher = AccountInfoFetching(
            accountInfoRepository: AnyDataProviderRepository(accountInfoRepository),
            chainRegistry: chainRegistry,
            operationQueue: OperationManagerFacade.sharedDefaultQueue
        )
        let chainsIssuesCenter = ChainsIssuesCenter(
            wallet: wallet,
            networkIssuesCenter: NetworkIssuesCenter.shared,
            eventCenter: EventCenter.shared,
            missingAccountHelper: missingAccountHelper,
            accountInfoFetcher: accountInfoFetcher
        )
        let chainSettingsRepositoryFactory = ChainSettingsRepositoryFactory(storageFacade: UserDataStorageFacade.shared)
        let chainSettingsRepostiry = chainSettingsRepositoryFactory.createAsyncRepository()
        let operationQueue = OperationManagerFacade.sharedDefaultQueue
        let pricesService = PricesService.shared
        let accountInfoRemoteService = makeRemoteBalanceService(
            chainRegistry: chainRegistry,
            accountInfoRepository: accountInfoRepository,
            ethereumRemoteBalanceFetching: ethereumRemoteBalanceFetching
        )

        let interactor = ChainAssetListInteractor(
            wallet: wallet,
            eventCenter: EventCenter.shared,
            accountRepository: AnyDataProviderRepository(accountRepository),
            accountInfoFetchingProvider: accountInfoFetching,
            dependencyContainer: dependencyContainer,
            ethRemoteBalanceFetching: ethereumRemoteBalanceFetching,
            chainAssetFetching: chainAssetFetching,
            userDefaultsStorage: SettingsManager.shared,
            chainsIssuesCenter: chainsIssuesCenter,
            chainSettingsRepository: AsyncAnyRepository(chainSettingsRepostiry),
            chainRegistry: ChainRegistryFacade.sharedRegistry,
            accountInfoRemoteService: accountInfoRemoteService,
            pricesService: pricesService,
            operationQueue: operationQueue
        )
        return configurePresentation(
            wallet: wallet,
            keyboardAdoptable: keyboardAdoptable,
            showsDiscovery: showsDiscovery,
            localizationManager: localizationManager,
            interactor: interactor
        )
    }

    private static func makeRemoteBalanceService(
        chainRegistry: ChainRegistryProtocol & SSFChainRegistry.ChainRegistryProtocol,
        accountInfoRepository: AnyDataProviderRepository<AccountInfoStorageWrapper>,
        ethereumRemoteBalanceFetching: EthereumRemoteBalanceFetching
    ) -> AccountInfoRemoteServiceDefault {
        let storagePerformer = SSFStorageQueryKit.StorageRequestPerformerDefault(
            chainRegistry: chainRegistry
        )

        let tonBalanceRepositoryWrapper = BalanceRepositoryCacheWrapper(
            logger: Logger.shared,
            repository: accountInfoRepository,
            operationManager: OperationManagerFacade.sharedManager
        )

        let dynamicChainRepository = ChainRepositoryFactory().createAsyncRepository()
        let tonJettonInjector = TonJettonInjectorImpl(
            chainModelRepository: AsyncAnyRepository(dynamicChainRepository),
            eventCenter: EventCenter.shared,
            logger: Logger.shared
        )
        let dynamicAssetCatalogInjector = DynamicAssetCatalogInjectorImpl(
            chainModelRepository: AsyncAnyRepository(dynamicChainRepository),
            eventCenter: EventCenter.shared,
            logger: Logger.shared
        )

        let tonRemoteBalanceFetching = TonRemoteBalanceFetchingImpl(
            chainRegistry: chainRegistry,
            repositoryWrapper: tonBalanceRepositoryWrapper,
            jettonInjector: tonJettonInjector,
            indexer: TonIndexerBalances.shared
        )

        return AccountInfoRemoteServiceDefault(
            ethereumRemoteBalanceFetching: ethereumRemoteBalanceFetching,
            tonRemoteBalanceFetching: tonRemoteBalanceFetching,
            bitcoinBalanceSync: BitcoinBalanceSync(discovery: BitcoinReceiveDiscovery(client: BitcoinFailoverIndexerClient())),
            solanaBalanceSync: SolanaRpcBalanceSync.mainnet,
            dynamicAssetCatalogInjector: dynamicAssetCatalogInjector,
            storagePerformer: storagePerformer
        )
    }

    static func configurePresentation(
        wallet: MetaAccountModel,
        keyboardAdoptable: Bool,
        showsDiscovery: Bool = true,
        localizationManager: LocalizationManagerProtocol,
        interactor: ChainAssetListInteractorInput
    ) -> ChainAssetListModuleCreationResult? {
        let router = ChainAssetListRouter()
        let viewModelFactory = ChainAssetListViewModelFactory(
            assetBalanceFormatterFactory: AssetBalanceFormatterFactory(),
            sendVetoedChainIds: { PortfolioVisibilityContext.sendVetoedChainIds(gate: .production) }
        )

        let presenter = ChainAssetListPresenter(
            interactor: interactor,
            router: router,
            localizationManager: localizationManager,
            wallet: wallet,
            viewModelFactory: viewModelFactory,
            showsDiscovery: showsDiscovery
        )

        let bannersModule = Self.configureBannersModule(moduleOutput: presenter)
        let bannersViewController = bannersModule?.view.controller
        let view = ChainAssetListViewController(
            bannersViewController: bannersViewController,
            output: presenter,
            keyboardAdoptable: keyboardAdoptable,
            localizationManager: localizationManager
        )

        return (view, presenter)
    }

    private static func configureBannersModule(moduleOutput: BannersModuleOutput?) -> BannersModuleCreationResult? {
        BannersAssembly.configureModule(output: moduleOutput, type: .independent, wallet: nil)
    }
}
