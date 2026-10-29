import Foundation
import RobinHood
import XCTest
@testable import fearless

// Hold only the callback after the real repository fetch has finished. No
// repository data, notification delivery, or provider behavior is mocked.
final class StorageObservationFetchGate: OperationManagerProtocol {
    let fetched = XCTestExpectation(description: "initial real repository read completed")
    private let manager = OperationManager()
    private let lock = NSLock()
    private var claimed = false
    private var released = false
    private var callback: (() -> Void)?
    private var initialOperation: BaseOperation<[ChainStorageItem]>?

    func enqueue(operations: [Operation], in mode: OperationMode) {
        lock.lock()
        let first = !claimed ? operations.compactMap { $0 as? BaseOperation<[ChainStorageItem]> }.first : nil
        if let first {
            claimed = true
            initialOperation = first
            let completion = first.completionBlock
            first.completionBlock = { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let passThrough = self.released
                if !passThrough { self.callback = completion }
                self.lock.unlock()
                self.fetched.fulfill()
                if passThrough { completion?() }
            }
        }
        lock.unlock()
        manager.enqueue(operations: operations, in: mode)
    }

    func initialItems() throws -> [ChainStorageItem] {
        lock.lock()
        let operation = initialOperation
        lock.unlock()
        return try XCTUnwrap(operation?.result).get()
    }

    func release() {
        lock.lock()
        released = true
        let completion = callback
        callback = nil
        lock.unlock()
        completion?()
    }
}
