import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class RelaySubscriptionProvider<T: RobinHood.Identifiable & Equatable>: DataProviderProtocol {
    typealias Model = T
    let executionQueue = OperationQueue()
    weak var observer: AnyObject?
    var queue: DispatchQueue?
    var options: DataProviderObserverOptions?
    var update: (([DataProviderChange<T>]) -> Void)?
    var failure: ((Error) -> Void)?
    func fetch(
        by _: String,
        completionBlock _: ((Result<T?, Error>?) -> Void)?
    ) -> CompoundOperationWrapper<T?> {
        .createWithError(NSError(domain: "unexpected fetch", code: 1))
    }

    func fetch(
        page _: UInt,
        completionBlock _: ((Result<[T], Error>?) -> Void)?
    ) -> CompoundOperationWrapper<[T]> {
        .createWithError(NSError(domain: "unexpected fetch", code: 2))
    }

    func addObserver(
        _ observer: AnyObject, deliverOn queue: DispatchQueue?,
        executing updateBlock: @escaping ([DataProviderChange<T>]) -> Void,
        failing failureBlock: @escaping (Error) -> Void, options: DataProviderObserverOptions
    ) {
        self.observer = observer; self.queue = queue; self.options = options
        update = updateBlock; failure = failureBlock
    }

    func removeObserver(_: AnyObject) { observer = nil; update = nil; failure = nil }
    func refresh() {}
}
