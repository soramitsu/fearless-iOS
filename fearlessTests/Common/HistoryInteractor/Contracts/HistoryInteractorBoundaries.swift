import Foundation
import RobinHood
import SSFModels
@testable import fearless

final class HistoryPageCall: CancellableCall {
    let address: String
    let asset: AssetModel
    let chain: ChainModel
    let filters: [WalletTransactionHistoryFilter]
    let pagination: Pagination
    private let queue: DispatchQueue
    private let completion: TransactionHistoryBlock
    private(set) var cancelled = false

    init(
        address: String,
        asset: AssetModel,
        chain: ChainModel,
        filters: [WalletTransactionHistoryFilter],
        pagination: Pagination,
        queue: DispatchQueue,
        completion: @escaping TransactionHistoryBlock
    ) {
        self.address = address
        self.asset = asset
        self.chain = chain
        self.filters = filters
        self.pagination = pagination
        self.queue = queue
        self.completion = completion
    }

    func cancel() { cancelled = true }

    func complete(_ result: Result<AssetTransactionPageData?, Error>) async {
        await withCheckedContinuation { continuation in
            queue.async {
                if !self.cancelled { self.completion(result) }
                continuation.resume()
            }
        }
    }
}

final class HistoryPageService: HistoryServiceProtocol {
    private(set) var calls: [HistoryPageCall] = []

    // Required HistoryServiceProtocol signature.
    // swiftlint:disable:next function_parameter_count
    func fetchTransactionHistory(
        for address: String, asset: AssetModel, chain: ChainModel,
        filters: [WalletTransactionHistoryFilter], pagination: Pagination,
        runCompletionIn queue: DispatchQueue, completionBlock: @escaping TransactionHistoryBlock
    ) -> CancellableCall {
        let call = HistoryPageCall(
            address: address,
            asset: asset,
            chain: chain,
            filters: filters,
            pagination: pagination,
            queue: queue,
            completion: completionBlock
        )
        calls.append(call)
        return call
    }
}

final class HistoryInteractorDependencies: WalletTransactionHistoryDependencyContaining {
    typealias Dependencies = WalletTransactionHistoryDependencyContainer.WalletTransactionHistoryDependencies
    var dependencies: Dependencies?
    var next: Dependencies
    var failure: Error?
    private(set) var creations: [(ChainAsset, MetaAccountModel)] = []

    init(provider: SingleValueProvider<AssetTransactionPageData>, service: HistoryPageService) {
        next = Dependencies(dataProvider: provider, historyService: service)
    }

    func createDependencies(for chainAsset: ChainAsset, selectedAccount: MetaAccountModel) throws {
        creations.append((chainAsset, selectedAccount))
        if let failure = failure { throw failure }
        dependencies = next
    }
}

final class HistoryInteractorOutput: WalletTransactionHistoryInteractorOutputProtocol {
    private(set) var resets = 0
    var onReset: (() -> Void)?

    func didResetHistory() {
        resets += 1
        deliveries.removeAll()
        onReset?()
    }

    private(set) var deliveries: [(page: AssetTransactionPageData, reload: Bool)] = []
    private(set) var filterDeliveries: [[FilterSet]] = []
    private(set) var failures: [Bool] = []
    private(set) var unsupportedCount = 0
    var onPage: (() -> Void)?
    var onFailure: (() -> Void)?

    func didReceive(pageData: AssetTransactionPageData, reload: Bool) {
        deliveries.append((pageData, reload))
        onPage?()
    }

    func didReceive(filters: [FilterSet]) { filterDeliveries.append(filters) }
    func didReceiveUnsupported() { unsupportedCount += 1 }
    func didReceiveHistoryFailure(hasCachedHistory: Bool) {
        failures.append(hasCachedHistory)
        onFailure?()
    }
}

final class HistoryInteractorEvents: EventCenterProtocol {
    weak var observer: EventVisitorProtocol?
    private(set) var additions = 0
    private(set) var dispatchQueue: DispatchQueue?

    func add(observer: EventVisitorProtocol, dispatchIn queue: DispatchQueue?) {
        dispatchQueue = queue
        self.observer = observer
        additions += 1
    }

    func remove(observer: EventVisitorProtocol) {
        if self.observer === observer { self.observer = nil }
    }

    func notify(with event: EventProtocol) {
        let deliver = { [weak self] in
            if let observer = self?.observer { event.accept(visitor: observer) }
        }
        // Inline main-thread delivery keeps fixture actions deterministic while preserving queue ownership.
        if let queue = dispatchQueue, !(queue === DispatchQueue.main && Thread.isMainThread) {
            queue.async(execute: deliver)
        } else {
            deliver()
        }
    }
}

final class HistoryInteractorLogger: LoggerProtocol {
    private(set) var errors: [String] = []
    private(set) var debugMessages: [String] = []
    var onError: (() -> Void)?
    func error(message: String, file _: String, function _: String, line _: Int) {
        errors.append(message)
        onError?()
    }

    func debug(message: String, file _: String, function _: String, line _: Int) { debugMessages.append(message) }
    func customError(error: Error, file _: String, function _: String, line _: Int) { errors.append("\(error)") }
    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func warning(message _: String, file _: String, function _: String, line _: Int) {}
}
