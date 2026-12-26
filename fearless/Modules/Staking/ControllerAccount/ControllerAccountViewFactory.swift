import Foundation
import SoraFoundation
import SoraKeystore
import SSFUtils
import RobinHood
import SSFModels
#if canImport(SSFAccountManagmentStorage)
    import SSFAccountManagmentStorage
#endif

struct ControllerAccountViewFactory {
    static func createView(
        chain: ChainModel,
        asset: AssetModel,
        selectedAccount: MetaAccountModel
    ) -> ControllerAccountViewProtocol? {
        guard
            let account = selectedAccount.fetch(for: chain.accountRequest()),
            let interactor = createInteractor(
                chain: chain,
                asset: asset,
                selectedAccount: selectedAccount
            )
        else {
            return nil
        }

        let wireframe = ControllerAccountWireframe()

        let viewModelFactory = ControllerAccountViewModelFactory(
            currentAccountItem: account,
            iconGenerator: UniversalIconGenerator()
        )

        let dataValidatingFactory = StakingDataValidatingFactory(presentable: wireframe)
        let balanceViewModelFactory = BalanceViewModelFactory(targetAssetInfo: asset.displayInfo, selectedMetaAccount: selectedAccount)

        let presenter = ControllerAccountPresenter(
            wireframe: wireframe,
            interactor: interactor,
            viewModelFactory: viewModelFactory,
            applicationConfig: ApplicationConfig.shared,
            chain: chain,
            asset: asset,
            selectedAccount: selectedAccount,
            dataValidatingFactory: dataValidatingFactory,
            balanceViewModelFactory: balanceViewModelFactory
        )

        let view = ControllerAccountViewController(
            presenter: presenter,
            localizationManager: LocalizationManager.shared
        )
        presenter.view = view
        dataValidatingFactory.view = view
        interactor.presenter = presenter

        return view
    }

    private static func createInteractor(
        chain: ChainModel,
        asset: AssetModel,
        selectedAccount: MetaAccountModel
    ) -> ControllerAccountInteractor? {
        let chainRegistry = ChainRegistryFacade.sharedRegistry
        let chainAsset = ChainAsset(chain: chain, asset: asset)

        guard
            let connection = chainRegistry.getConnection(for: chain.chainId),
            let runtimeService = chainRegistry.getRuntimeProvider(for: chain.chainId),
            let accountResponse = selectedAccount.fetch(for: chain.accountRequest()) else {
            return nil
        }

        let operationManager = OperationManagerFacade.sharedManager

        let extrinsicService = ExtrinsicService(
            accountId: accountResponse.accountId,
            chainFormat: chain.chainFormat,
            cryptoType: accountResponse.cryptoType,
            runtimeRegistry: runtimeService,
            engine: connection,
            expectedGenesisHash: chain.chainId,
            operationManager: operationManager
        )

        let substrateStorageFacade = SubstrateDataStorageFacade.shared

        let stakingLocalSubscriptionFactory = RelaychainStakingLocalSubscriptionFactory(
            chainRegistry: chainRegistry,
            storageFacade: substrateStorageFacade,
            operationManager: operationManager,
            logger: Logger.shared
        )

        let feeProxy = ExtrinsicFeeProxy()

        let storageRequestFactory = StorageRequestFactory(
            remoteFactory: StorageKeyFactory(),
            operationManager: operationManager
        )

        let accountRepository = AccountRepositoryFactory.createRepository()

        let callFactory = SubstrateCallFactoryDefault(runtimeService: runtimeService)

        return ControllerAccountInteractor(
            accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapter(
                walletLocalSubscriptionFactory: WalletLocalSubscriptionFactory.shared,
                selectedMetaAccount: selectedAccount
            ),
            stakingLocalSubscriptionFactory: stakingLocalSubscriptionFactory,
            runtimeService: runtimeService,
            accountRepository: accountRepository,
            operationManager: operationManager,
            feeProxy: feeProxy,
            extrinsicService: extrinsicService,
            storageRequestFactory: storageRequestFactory,
            engine: connection,
            chainAsset: chainAsset,
            selectedAccount: selectedAccount,
            callFactory: callFactory
        )
    }
}
