import Foundation
import RobinHood
@testable import fearless

final class HistoryCacheSourceCall {
    private let lock = NSLock()
    private let gate = BlockOperation {}
    private var response: Result<AssetTransactionPageData?, Error> =
        .failure(HistoryInteractorFailure.sourceNotCompleted)
    private var released = false
    lazy var operation: ClosureOperation<AssetTransactionPageData?> = {
        let operation = ClosureOperation<AssetTransactionPageData?> { [weak self] in
            guard let self = self else { throw HistoryInteractorFailure.sourceNotCompleted }
            self.lock.lock()
            defer { self.lock.unlock() }
            return try self.response.get()
        }
        operation.addDependency(gate)
        return operation
    }()

    func complete(_ result: Result<AssetTransactionPageData?, Error>) {
        lock.lock()
        guard !released else { lock.unlock(); return }
        response = result
        released = true
        lock.unlock()
        gate.start()
    }

    func close() {
        operation.cancel()
        complete(.failure(HistoryInteractorFailure.sourceNotCompleted))
    }
}

final class HistoryCacheSource: SingleValueProviderSourceProtocol {
    typealias Model = AssetTransactionPageData
    private let lock = NSLock()
    private var recorded: [HistoryCacheSourceCall] = []
    private var notification: (() -> Void)?

    var calls: [HistoryCacheSourceCall] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func onNextCall(_ callback: @escaping () -> Void) {
        lock.lock()
        notification = callback
        lock.unlock()
    }

    func fetchOperation() -> CompoundOperationWrapper<Model?> {
        let call = HistoryCacheSourceCall()
        let wrapper = CompoundOperationWrapper(targetOperation: call.operation)
        lock.lock()
        recorded.append(call)
        let callback = notification
        notification = nil
        lock.unlock()
        callback?()
        return wrapper
    }
}
