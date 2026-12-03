import Foundation
import RobinHood
import XCTest
@testable import fearless

final class HistoryCacheWitness {
    var onDelivery: (() -> Void)?
    func received() {
        let callback = onDelivery
        onDelivery = nil
        callback?()
    }
}

final class HistoryCacheContext {
    let repository: HistoryCacheRepository
    let source = HistoryCacheSource()
    let witness = HistoryCacheWitness()
    let queue = OperationQueue()
    let syncQueue = DispatchQueue(label: "history-interactor-contracts.cache")
    let provider: SingleValueProvider<AssetTransactionPageData>

    init(cached: AssetTransactionPageData?) throws {
        repository = try HistoryCacheRepository(cached: cached)
        queue.maxConcurrentOperationCount = 1
        provider = SingleValueProvider(
            targetIdentifier: "history-contract", source: AnySingleValueProviderSource(source),
            repository: AnyDataProviderRepository(repository), updateTrigger: DataProviderEventTrigger.onAddObserver,
            executionQueue: queue, serialSyncQueue: syncQueue
        )
    }

    @MainActor
    func addWitness(in test: XCTestCase) async {
        let delivered = test.expectation(description: "Witness registered after SUT's initial cache callback")
        witness.onDelivery = { delivered.fulfill() }
        provider.addObserver(
            witness,
            deliverOn: .main,
            executing: { [witness] _ in witness.received() },
            failing: { [witness] _ in witness.received() },
            options: DataProviderObserverOptions(
                alwaysNotifyOnRefresh: true,
                waitsInProgressSyncOnAdd: false
            )
        )
        await test.fulfillment(of: [delivered], timeout: 3)
    }

    @MainActor
    func complete(
        _ result: Result<AssetTransactionPageData?, Error>,
        in test: XCTestCase,
        at index: Int = 0
    ) async throws {
        let call = try XCTUnwrap(source.calls.dropFirst(index).first)
        let delivered = test.expectation(description: "Real provider delivered source result to all prior observers")
        witness.onDelivery = { delivered.fulfill() }
        call.complete(result)
        await test.fulfillment(of: [delivered], timeout: 3)
    }

    @MainActor
    func refresh(_ result: Result<AssetTransactionPageData?, Error>, in test: XCTestCase) async throws {
        let index = source.calls.count
        let started = test.expectation(description: "Real provider started another source operation")
        source.onNextCall { started.fulfill() }
        provider.refresh()
        await test.fulfillment(of: [started], timeout: 3)
        try await complete(result, in: test, at: index)
    }

    func close(observer: AnyObject) async {
        provider.removeObserver(observer)
        provider.removeObserver(witness)
        // This fence is cleanup only; test assertions use actual callback acknowledgements.
        syncQueue.sync {}
        source.calls.forEach { $0.close() }
        queue.cancelAllOperations()
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                self.queue.waitUntilAllOperationsAreFinished()
                self.syncQueue.async {
                    DispatchQueue.main.async { continuation.resume() }
                }
            }
        }
    }
}
