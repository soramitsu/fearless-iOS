import Foundation
import RobinHood
import SSFAssetManagmentStorage
import XCTest
@testable import fearless

final class StorageObservationStartupFixture {
    let facade = SubstrateStorageTestFacade()
    let gate = StorageObservationFetchGate()
    let notificationQueue = DispatchQueue(label: "test.storage.startup.notifications")
    let providerQueue = DispatchQueue(label: "test.storage.startup.provider")
    let key: String
    let repository: CoreDataRepository<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem>
    let observable: CoreDataContextObservable<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem>
    let provider: StreamableProvider<ChainStorageItem>

    init(key: String = "startup-storage") throws {
        self.key = key
        repository = facade.createRepository(filter: NSPredicate.filterStorageItemsBy(identifier: key))
        observable = CoreDataContextObservable(
            service: facade.databaseService,
            mapper: AnyCoreDataMapper(repository.dataMapper),
            predicate: { $0.identifier == key },
            processingQueue: notificationQueue
        )
        provider = StreamableProvider(
            source: AnyStreamableSource(fearless.EmptyStreamableSource<ChainStorageItem>()),
            repository: AnyDataProviderRepository(repository),
            observable: AnyDataProviderRepositoryObservable(observable),
            operationManager: gate,
            serialQueue: providerQueue
        )
        let ready = XCTestExpectation(description: "Core Data notification observer started")
        var failure: Error?
        observable.start { failure = $0; ready.fulfill() }
        guard XCTWaiter.wait(for: [ready], timeout: 2) == .completed else {
            throw NSError(domain: "storage observation fixture setup timeout", code: 1)
        }
        if let failure { throw failure }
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
        // NSManagedObjectContextDidSave has already enqueued its notification.
        // Force its delivery attempt before releasing the held initial read.
        notificationQueue.sync {}
        let readback = repository.fetchOperation(by: key, options: RepositoryFetchOptions())
        let read = XCTestExpectation(description: "saved storage independently read back")
        readback.completionBlock = { read.fulfill() }
        OperationQueue().addOperation(readback)
        guard XCTWaiter.wait(for: [read], timeout: 2) == .completed else {
            throw NSError(domain: "storage observation fixture readback timeout", code: 1)
        }
        XCTAssertEqual(try XCTUnwrap(readback.result).get()?.data, data)
    }

    func drain() {
        providerQueue.sync {}
        notificationQueue.sync {}
        providerQueue.sync {}
        let delivered = XCTestExpectation(description: "main-queue provider delivery drained")
        DispatchQueue.main.async { delivered.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 2), .completed)
    }

    func close(observer: AnyObject) {
        gate.release()
        provider.removeObserver(observer)
        drain()
        let stopped = XCTestExpectation(description: "Core Data observer stopped")
        observable.stop { _ in stopped.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 2), .completed)
    }
}

final class StorageObservationRecorder {
    private(set) var changes: [[DataProviderChange<ChainStorageItem>]] = []
    private(set) var errors: [Error] = []

    var current: ChainStorageItem? {
        changes.flatMap { $0 }.reduce(nil) { value, change in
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
            failing: { [weak self] in self?.errors.append($0) },
            options: .substrateSource()
        )
        XCTAssertEqual(XCTWaiter.wait(for: [fixture.gate.fetched], timeout: 2), .completed)
    }
}
