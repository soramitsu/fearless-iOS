@testable import fearless
import RobinHood
import SSFModels
import XCTest

final class EraServiceProviderFixture: SubstrateDataProviderFactoryProtocol {
    let underlying: SubstrateDataProviderFactory
    private(set) var storageKeys: [String] = []

    init(facade: StorageFacadeProtocol, manager: OperationManagerProtocol) {
        underlying = SubstrateDataProviderFactory(facade: facade, operationManager: manager)
    }

    func createStashItemProvider(for address: String) -> StreamableProvider<StashItem> {
        underlying.createStashItemProvider(for: address)
    }

    func createStorageProvider(for key: String) -> ChainStorageProviderProtocol {
        storageKeys.append(key)
        return underlying.createStorageProvider(for: key)
    }
}

final class EraServiceFixture {
    let facade = SubstrateStorageTestFacade()
    let manager = OperationManager()
    let chain: ChainModel
    let provider: EraServiceProviderFixture
    let service: EraValidatorService

    init(requestTimeout: TimeInterval = 60) throws {
        chain = try XCTUnwrap(ChainModelGenerator.generate(count: 1).first)
        provider = EraServiceProviderFixture(facade: facade, manager: manager)
        service = EraValidatorService(
            chain: chain,
            storageFacade: facade,
            providerFactory: provider,
            operationManager: manager,
            eventCenter: EventCenterProtocolStub(),
            chainRegistry: ChainRegistryProtocolStub(),
            requestTimeout: requestTimeout
        )
    }

    func drain() {
        service.syncQueue.sync {}
    }
}
