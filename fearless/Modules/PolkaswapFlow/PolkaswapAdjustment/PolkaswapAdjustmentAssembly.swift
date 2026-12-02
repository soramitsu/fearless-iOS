import UIKit
import SoraFoundation
import SSFUtils
import RobinHood
import SoraKeystore
import SSFModels
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif

final class PolkaswapAdjustmentAssembly {
    static func configureModule(
        chainAsset: ChainAsset?,
        swapVariant: SwapVariant = .desiredInput,
        wallet: MetaAccountModel
    ) -> PolkaswapAdjustmentModuleCreationResult? {
        let chainRegistry = ChainRegistryFacade.sharedRegistry

        guard
            let xorChainAsset = chainRegistry.getChain(for: Chain.soraMain.genesisHash)?.utilityChainAssets().first,
            let connection = chainRegistry.getConnection(for: xorChainAsset.chain.chainId),
            let accountResponse = wallet.fetch(for: xorChainAsset.chain.accountRequest()),
            let runtimeService = chainRegistry.getRuntimeProvider(for: xorChainAsset.chain.chainId)
        else {
            return nil
        }
        let localizationManager = LocalizationManager.shared
        let operationManager = makeOperationManager()

        let repositoryFacade = SubstrateDataStorageFacade.shared

        let accountInfoSubscriptionAdapter = AccountInfoSubscriptionAdapter(
            walletLocalSubscriptionFactory: WalletLocalSubscriptionFactory.shared,
            selectedMetaAccount: wallet
        )

        let storageOperationFactory = StorageRequestFactory(
            remoteFactory: StorageKeyFactory(),
            operationManager: operationManager
        )

        let operationFactory = PolkaswapOperationFactory(
            storageRequestFactory: storageOperationFactory,
            chainRegistry: chainRegistry,
            chainId: xorChainAsset.chain.chainId
        )
        let logger = Logger.shared

        let subscriptionService = PolkaswapRemoteSubscriptionService(
            connection: connection,
            logger: logger
        )

        let extrinsicService = ExtrinsicService(
            accountId: accountResponse.accountId,
            chainFormat: xorChainAsset.chain.chainFormat,
            cryptoType: accountResponse.cryptoType,
            runtimeRegistry: runtimeService,
            engine: connection,
            expectedGenesisHash: xorChainAsset.chain.chainId,
            operationManager: operationManager
        )

        let mapper = PolkaswapSettingMapper()
        let settingsRepository: CoreDataRepository<PolkaswapRemoteSettings, SSFAssetManagmentStorage.CDPolkaswapRemoteSettings> =
            repositoryFacade.createRepository(
                filter: nil,
                sortDescriptors: [],
                mapper: AnyCoreDataMapper(mapper)
            )

        let callFactory = SubstrateCallFactoryDefault(runtimeService: runtimeService)

        let interactor = PolkaswapAdjustmentInteractor(
            xorChainAsset: xorChainAsset,
            subscriptionService: subscriptionService,
            accountInfoSubscriptionAdapter: accountInfoSubscriptionAdapter,
            feeProxy: ExtrinsicFeeProxy(cachesSuccessfulFees: false),
            settingsRepository: AnyDataProviderRepository(settingsRepository),
            extrinsicService: extrinsicService,
            operationFactory: operationFactory,
            operationManager: operationManager,
            userDefaultsStorage: SettingsManager.shared,
            callFactory: callFactory
        )
        let router = PolkaswapAdjustmentRouter()

        let viewModelFactory = PolkaswapAdjustmentViewModelFactory(
            wallet: wallet,
            xorChainAsset: xorChainAsset,
            assetBalanceFormatterFactory: AssetBalanceFormatterFactory()
        )

        let dataValidatingFactory = SendDataValidatingFactory(presentable: router)
        let presenter = PolkaswapAdjustmentPresenter(
            wallet: wallet,
            xorChainAsset: xorChainAsset,
            swapChainAsset: chainAsset,
            viewModelFactory: viewModelFactory,
            dataValidatingFactory: dataValidatingFactory,
            interactor: interactor,
            router: router,
            swapVariant: swapVariant,
            localizationManager: localizationManager
        )

        guard
            let bannersModule = Self.configureBannersModule(output: presenter, wallet: wallet)
        else {
            return nil
        }

        let view = PolkaswapAdjustmentViewController(
            output: presenter,
            bannersViewController: bannersModule.view.controller,
            localizationManager: localizationManager
        )
        dataValidatingFactory.view = view
        presenter.bannersModuleInput = bannersModule.input

        return (view, presenter)
    }

    /// Fees and pair checks get their own queue, so a backlog elsewhere in the app cannot hold them back.
    private static func makeOperationManager() -> OperationManagerProtocol {
        let operationQueue = OperationQueue()
        operationQueue.name = "jp.co.soramitsu.fearless.polkaswap"
        operationQueue.qualityOfService = .userInitiated
        operationQueue.maxConcurrentOperationCount = 8
        return OperationManager(operationQueue: operationQueue)
    }

    // MARK: - Cofigure Modules

    private static func configureBannersModule(
        output: BannersModuleOutput?,
        wallet: MetaAccountModel
    ) -> BannersModuleCreationResult? {
        BannersAssembly.configureModule(output: output, type: .embed, wallet: wallet)
    }
}
