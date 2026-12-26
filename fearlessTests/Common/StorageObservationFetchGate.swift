import CoreData
import Foundation
import RobinHood
import XCTest
@testable import fearless

/// Hold publication, not the Core Data context. The forwarded production block installs
/// its token, fetches, and enqueues the initial value before this explicit context barrier.
final class StorageObservationFetchGate: CoreDataServiceProtocol {
    private enum InvocationFailure {
        case error(Error)
        case missingContext
    }

    private let service: CoreDataServiceProtocol
    private let key: String
    private let mapper: AnyCoreDataMapper<ChainStorageItem, fearless.CDChainStorageItem>
    private let publicationQueue: DispatchQueue
    private let lock = NSLock()
    private var claimed = false
    private var released = false
    private var result: Result<[ChainStorageItem], Error>?
    private var injectedFailure: InvocationFailure?
    private(set) var fetched = XCTestExpectation(description: "atomic provider registration and read completed")

    var configuration: CoreDataServiceConfigurationProtocol {
        service.configuration
    }

    init(
        service: CoreDataServiceProtocol,
        key: String,
        mapper: AnyCoreDataMapper<ChainStorageItem, fearless.CDChainStorageItem>,
        publicationQueue: DispatchQueue
    ) {
        self.service = service
        self.key = key
        self.mapper = mapper
        self.publicationQueue = publicationQueue
        publicationQueue.suspend()
    }

    deinit { release() }

    func performAsync(block: @escaping CoreDataContextInvocationBlock) {
        lock.lock()
        let capture = !claimed
        claimed = true
        let expectation = fetched
        let failure = injectedFailure
        injectedFailure = nil
        lock.unlock()
        service.performAsync { context, error in
            let deliveredContext: NSManagedObjectContext?
            let deliveredError: Error?
            switch failure {
            case let .error(injected):
                deliveredContext = nil
                deliveredError = injected
            case .missingContext:
                deliveredContext = nil
                deliveredError = nil
            case nil:
                deliveredContext = context
                deliveredError = error
            }
            block(deliveredContext, deliveredError)
            guard capture else { return }
            let snapshot = Result<[ChainStorageItem], Error> {
                if let deliveredError {
                    throw deliveredError
                }
                guard let deliveredContext else { throw ChainStorageObservationError.missingContext }
                let request = NSFetchRequest<fearless.CDChainStorageItem>(entityName: "CDChainStorageItem")
                request.predicate = NSPredicate.filterStorageItemsBy(identifier: self.key)
                return try deliveredContext.fetch(request).map { try self.mapper.transform(entity: $0) }
            }
            self.lock.lock()
            self.result = snapshot
            self.lock.unlock()
            expectation.fulfill()
        }
    }

    func initialItems() throws -> [ChainStorageItem] {
        lock.lock()
        let snapshot = result
        lock.unlock()
        return try XCTUnwrap(snapshot).get()
    }

    func holdNextRead() {
        lock.lock()
        if released {
            publicationQueue.suspend()
        }
        released = false
        claimed = false
        result = nil
        fetched = XCTestExpectation(description: "next atomic provider registration and read completed")
        lock.unlock()
    }

    /// A nil error deliberately exercises the malformed nil-context/no-error service contract.
    func failNextInvocation(with error: Error?) {
        lock.lock()
        injectedFailure = error.map(InvocationFailure.error) ?? .missingContext
        lock.unlock()
    }

    func release() {
        lock.lock()
        let resume = !released
        released = true
        lock.unlock()
        if resume {
            publicationQueue.resume()
        }
    }

    func close() throws {
        release(); try service.close()
    }

    func drop() throws {
        try service.drop()
    }
}
