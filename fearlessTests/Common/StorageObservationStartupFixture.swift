import CoreData
import Foundation
import RobinHood
import XCTest
@testable import fearless

private final class StorageObservationFacade: StorageFacadeProtocol {
    let underlying: StorageFacadeProtocol
    let databaseService: CoreDataServiceProtocol

    init(underlying: StorageFacadeProtocol, databaseService: CoreDataServiceProtocol) {
        self.underlying = underlying
        self.databaseService = databaseService
    }

    func createRepository<T: Identifiable, U: NSManagedObject>(
        filter: NSPredicate?, sortDescriptors: [NSSortDescriptor], mapper: AnyCoreDataMapper<T, U>
    ) -> CoreDataRepository<T, U> {
        underlying.createRepository(filter: filter, sortDescriptors: sortDescriptors, mapper: mapper)
    }

    func createAsyncRepository<T: Identifiable, U: NSManagedObject>(
        filter: NSPredicate?, sortDescriptors: [NSSortDescriptor], mapper: AnyCoreDataMapper<T, U>
    ) -> AsyncCoreDataRepositoryDefault<T, U> {
        underlying.createAsyncRepository(filter: filter, sortDescriptors: sortDescriptors, mapper: mapper)
    }
}

final class StorageObservationStartupFixture {
    let facade: SubstrateStorageTestFacade
    let gate: StorageObservationFetchGate
    let providerQueue: DispatchQueue
    let key: String
    let repository: CoreDataRepository<ChainStorageItem, fearless.CDChainStorageItem>
    let provider: ChainStorageProviderProtocol

    init(key: String = "startup-storage") throws {
        self.key = key
        let facade = SubstrateStorageTestFacade()
        self.facade = facade
        let repository: CoreDataRepository<ChainStorageItem, fearless.CDChainStorageItem> =
            facade.createRepository(filter: NSPredicate.filterStorageItemsBy(identifier: key))
        self.repository = repository
        let providerQueue = DispatchQueue(label: "test.storage.startup.provider")
        self.providerQueue = providerQueue
        let gate = StorageObservationFetchGate(
            service: facade.databaseService, key: key,
            mapper: AnyCoreDataMapper(repository.dataMapper), publicationQueue: providerQueue
        )
        self.gate = gate
        let observingFacade = StorageObservationFacade(underlying: facade, databaseService: gate)
        provider = SubstrateDataProviderFactory(
            facade: observingFacade, operationManager: OperationManager(), storageObservationQueue: providerQueue
        ).createStorageProvider(for: key)
        XCTAssertTrue(provider is CoreDataChainStorageProvider, "Exercise the actual app factory and provider")
    }

    func write(_ data: Data?) throws {
        let key = key
        let operation = repository.saveOperation({
            data.map { [ChainStorageItem(identifier: key, data: $0)] } ?? []
        }, { data == nil ? [key] : [] })
        let saved = XCTestExpectation(description: "real Core Data save completed")
        operation.completionBlock = { saved.fulfill() }
        OperationQueue().addOperation(operation)
        guard XCTWaiter.wait(for: [saved], timeout: 2) == .completed else {
            throw NSError(domain: "storage observation fixture save timeout", code: 1)
        }
        _ = try XCTUnwrap(operation.result).get()
        let readback = repository.fetchOperation(by: key, options: RepositoryFetchOptions())
        let read = XCTestExpectation(description: "saved storage independently read back")
        readback.completionBlock = { read.fulfill() }
        OperationQueue().addOperation(readback)
        guard XCTWaiter.wait(for: [read], timeout: 2) == .completed else {
            throw NSError(domain: "storage observation fixture readback timeout", code: 1)
        }
        XCTAssertEqual(try XCTUnwrap(readback.result).get()?.data, data)
    }

    func mutateStorage(_ mutation: @escaping (NSManagedObjectContext) throws -> Void) throws {
        let completed = XCTestExpectation(description: "direct real Core Data mutation completed")
        var result: Result<Void, Error>?
        facade.databaseService.performAsync { context, error in
            result = Result {
                if let error {
                    throw error
                }
                let context = try XCTUnwrap(context)
                try mutation(context)
                try context.save()
            }
            completed.fulfill()
        }
        guard XCTWaiter.wait(for: [completed], timeout: 2) == .completed else {
            throw NSError(domain: "storage observation fixture mutation timeout", code: 1)
        }
        try XCTUnwrap(result).get()
    }

    /// This is a scheduling barrier, not an assertion that an asynchronous delivery has completed.
    /// Behavior tests await their observable value/callback count separately with the same 2s bound.
    func drain() {
        providerQueue.sync {}
        let scheduled = XCTestExpectation(description: "main queue scheduling barrier")
        DispatchQueue.main.async { scheduled.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [scheduled], timeout: 2), .completed)
    }

    func close(observer: AnyObject) {
        provider.removeObserver(observer)
        gate.release()
        drain()
    }
}

final class StorageObservationRecorder {
    private(set) var changes: [[DataProviderChange<ChainStorageItem>]] = []
    private(set) var errors: [Error] = []

    var current: ChainStorageItem? {
        changes.flatMap { $0 }.reduce(nil) { _, change in
            switch change {
            case let .insert(item), let .update(item): return item
            case .delete: return nil
            }
        }
    }

    func subscribe(to fixture: StorageObservationStartupFixture) {
        fixture.provider.addObserver(
            self, deliverOn: .main,
            executing: { [weak self] in self?.changes.append($0) },
            failing: { [weak self] in self?.errors.append($0) }
        )
        XCTAssertEqual(XCTWaiter.wait(for: [fixture.gate.fetched], timeout: 2), .completed)
    }

    func waitForValue(_ data: Data?, minimumCallbacks: Int = 1) {
        let delivered = XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in
            guard let self else { return false }
            return self.changes.count >= minimumCallbacks && self.current?.data == data
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 2), .completed)
    }

    func waitForErrors(_ count: Int) {
        let delivered = XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in
            self?.errors.count == count
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 2), .completed)
    }
}
