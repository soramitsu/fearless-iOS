import Foundation
import RobinHood
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif

protocol SubstrateDataProviderFactoryProtocol {
    func createStashItemProvider(for address: String, chainId: String) -> StreamableProvider<StashItem>
    func createStorageProvider(for key: String) -> StreamableProvider<ChainStorageItem>
}

final class SubstrateDataProviderFactory: SubstrateDataProviderFactoryProtocol {
    let facade: StorageFacadeProtocol
    let operationManager: OperationManagerProtocol
    let logger: LoggerProtocol?

    init(
        facade: StorageFacadeProtocol,
        operationManager: OperationManagerProtocol,
        logger: LoggerProtocol? = nil
    ) {
        self.facade = facade
        self.operationManager = operationManager
        self.logger = logger
    }

    func createStashItemProvider(for address: String, chainId: String) -> StreamableProvider<StashItem> {
        let mapper: CodableCoreDataMapper<StashItem, CDStashItem> =
            CodableCoreDataMapper(entityIdentifierFieldName: #keyPath(CDStashItem.stash))

        let storedAddress = StashItem.storageAddress(address, chainId: chainId)
        let filter = NSPredicate.filterByStashOrController(storedAddress)
        let repository: CoreDataRepository<StashItem, CDStashItem> = facade
            .createRepository(
                filter: filter,
                sortDescriptors: [],
                mapper: AnyCoreDataMapper(mapper)
            )

        let observable = CoreDataContextObservable(
            service: facade.databaseService,
            mapper: AnyCoreDataMapper(mapper),
            predicate: { $0.stash == storedAddress || $0.controller == storedAddress }
        )

        let logger = logger

        observable.start { error in
            if let error = error {
                logger?.error("Did receive error: \(error)")
            }
        }

        return StreamableProvider<StashItem>(
            source: AnyStreamableSource(EmptyStreamableSource()),
            repository: AnyDataProviderRepository(repository),
            observable: AnyDataProviderRepositoryObservable(observable),
            operationManager: operationManager
        )
    }

    func createStorageProvider(for key: String) -> StreamableProvider<ChainStorageItem> {
        let filter = NSPredicate.filterStorageItemsBy(identifier: key)
        let storage: CoreDataRepository<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem> =
            facade.createRepository(filter: filter)
        let source = EmptyStreamableSource<ChainStorageItem>()
        let observable = CoreDataContextObservable(
            service: facade.databaseService,
            mapper: AnyCoreDataMapper(storage.dataMapper),
            predicate: { (object: SSFAssetManagmentStorage.CDChainStorageItem) in object.identifier == key }
        )

        observable.start { error in
            if let error = error {
                self.logger?.error("Can't start storage observing: \(error)")
            }
        }

        return StreamableProvider(
            source: AnyStreamableSource(source),
            repository: AnyDataProviderRepository(storage),
            observable: AnyDataProviderRepositoryObservable(observable),
            operationManager: operationManager
        )
    }
}
