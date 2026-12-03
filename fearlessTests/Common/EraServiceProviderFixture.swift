@testable import fearless
import RobinHood
import SSFModels
import XCTest

final class EraServiceProviderFixture: SubstrateDataProviderFactoryProtocol {
    private final class InitialDelivery {
        let group = DispatchGroup()
        private let lock = NSLock()
        private var pending = true

        init() {
            group.enter()
        }

        func complete() {
            lock.lock()
            defer { lock.unlock() }
            guard pending else { return }
            pending = false
            group.leave()
        }
    }

    private final class ObservedStorageProvider: ChainStorageProviderProtocol {
        let underlying: ChainStorageProviderProtocol
        let initialDelivery: InitialDelivery

        init(underlying: ChainStorageProviderProtocol, initialDelivery: InitialDelivery) {
            self.underlying = underlying
            self.initialDelivery = initialDelivery
        }

        func addObserver(
            _ observer: AnyObject,
            deliverOn queue: DispatchQueue,
            executing updateBlock: @escaping ([DataProviderChange<ChainStorageItem>]) -> Void,
            failing failureBlock: @escaping (Error) -> Void
        ) {
            let delivery = initialDelivery
            underlying.addObserver(observer, deliverOn: queue) { changes in
                updateBlock(changes)
                delivery.complete()
            } failing: { error in
                failureBlock(error)
                delivery.complete()
            }
        }

        func removeObserver(_ observer: AnyObject) {
            underlying.removeObserver(observer)
            initialDelivery.complete()
        }
    }

    let underlying: SubstrateDataProviderFactory
    private(set) var storageKeys: [String] = []
    private var initialDeliveries: [InitialDelivery] = []

    init(
        facade: StorageFacadeProtocol,
        manager: OperationManagerProtocol,
        storageObservationQueue: DispatchQueue? = nil
    ) {
        underlying = SubstrateDataProviderFactory(
            facade: facade,
            operationManager: manager,
            storageObservationQueue: storageObservationQueue
        )
    }

    func createStashItemProvider(for address: String, chainId: String) -> StreamableProvider<StashItem> {
        underlying.createStashItemProvider(for: address, chainId: chainId)
    }

    func createStorageProvider(for key: String) -> ChainStorageProviderProtocol {
        storageKeys.append(key)
        let delivery = InitialDelivery()
        initialDeliveries.append(delivery)
        return ObservedStorageProvider(
            underlying: underlying.createStorageProvider(for: key),
            initialDelivery: delivery
        )
    }

    func waitForInitialDelivery(until deadline: DispatchTime) -> DispatchTimeoutResult {
        for delivery in initialDeliveries where delivery.group.wait(timeout: deadline) == .timedOut {
            return .timedOut
        }
        return .success
    }
}

final class EraServiceFixture {
    let facade = SubstrateStorageTestFacade()
    let manager = OperationManager()
    let chain: ChainModel
    let provider: EraServiceProviderFixture
    let service: EraValidatorService

    init(requestTimeout: TimeInterval = 60, storageObservationQueue: DispatchQueue? = nil) throws {
        chain = try XCTUnwrap(ChainModelGenerator.generate(count: 1).first)
        provider = EraServiceProviderFixture(
            facade: facade,
            manager: manager,
            storageObservationQueue: storageObservationQueue
        )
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

    func drain(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(drain(until: .now() + 1), .success, file: file, line: line)
    }

    func drain(until deadline: DispatchTime) -> DispatchTimeoutResult {
        // setup/throttle must finish registering or removing before awaiting their callbacks.
        service.syncQueue.sync {}
        let result = provider.waitForInitialDelivery(until: deadline)
        service.syncQueue.sync {}
        return result
    }
}
