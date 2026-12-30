import RobinHood
import SoraFoundation
import SSFModels
import UIKit
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif

enum SendHomeAssembly {
    static func configureModule(wallet: MetaAccountModel) -> SendHomeViewController {
        let chainRepository = AnyDataProviderRepository(ChainRepositoryFactory().createRepository(
            for: NSPredicate.enabledCHain(),
            sortDescriptors: [NSSortDescriptor.chainsByAddressPrefix]
        ))
        let operationQueue = OperationQueue()
        operationQueue.qualityOfService = .userInitiated

        let accountInfoRepository = SubstrateRepositoryFactory(
            storageFacade: UserDataStorageFacade.shared
        ).createAccountInfoStorageItemRepository()

        // Use literal to avoid module-qualified #keyPath limitation
        let contactMapper: CodableCoreDataMapper<Contact, SSFAssetManagmentStorage.CDContact> =
            CodableCoreDataMapper(entityIdentifierFieldName: "address")
        let contactRepository: CoreDataRepository<Contact, SSFAssetManagmentStorage.CDContact> =
            SubstrateDataStorageFacade.shared.createRepository(
                filter: nil, sortDescriptors: [], mapper: AnyCoreDataMapper(contactMapper)
            )

        let store = SendHomeStore(
            wallet: wallet,
            chainAssetFetching: ChainAssetsFetching(chainRepository: chainRepository, operationQueue: operationQueue),
            accountInfoFetching: AccountInfoFetching(
                accountInfoRepository: accountInfoRepository,
                chainRegistry: ChainRegistryFacade.sharedRegistry,
                operationQueue: operationQueue
            ),
            contactRepository: AnyDataProviderRepository(contactRepository),
            balanceSubscription: WalletBalanceSubscriptionAdapter.shared,
            eventCenter: EventCenter.shared,
            operationQueue: operationQueue,
            canSend: canSend
        )
        let addressDefiner = AddressChainDefiner(
            operationManager: OperationManagerFacade.sharedManager,
            chainModelRepository: chainRepository,
            wallet: wallet
        )
        return SendHomeViewController(
            wallet: wallet,
            store: store,
            router: SendHomeRouter(),
            accepts: { address, chain in addressDefiner.validate(address: address, for: chain).isValidOrSame },
            offersNetworkTransfers: ReviewedXcmExecutionAuthority.isAvailable,
            localizationManager: LocalizationManager.shared
        )
    }

    /// The networks the send form can prepare a transfer on, by the wallet's own rule for them and the pause switches.
    static func canSend(from chain: ChainModel, wallet: MetaAccountModel) -> Bool {
        let paused = PortfolioVisibilityContext.sendVetoedChainIds(gate: .production)
        return !PortfolioVisibilityContext.isSendPaused(on: chain, wallet: wallet) &&
            !paused.contains { $0.caseInsensitiveCompare(chain.chainId) == .orderedSame }
    }
}
