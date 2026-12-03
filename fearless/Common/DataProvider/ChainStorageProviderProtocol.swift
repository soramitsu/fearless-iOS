import Foundation
import RobinHood

/// Observes one persisted storage key, beginning with its current value or an empty snapshot.
protocol ChainStorageProviderProtocol: AnyObject {
    func addObserver(
        _ observer: AnyObject,
        deliverOn queue: DispatchQueue,
        executing updateBlock: @escaping ([DataProviderChange<ChainStorageItem>]) -> Void,
        failing failureBlock: @escaping (Error) -> Void
    )

    func removeObserver(_ observer: AnyObject)
}

extension StreamableProvider: ChainStorageProviderProtocol where T == ChainStorageItem {
    func addObserver(
        _ observer: AnyObject,
        deliverOn queue: DispatchQueue,
        executing updateBlock: @escaping ([DataProviderChange<ChainStorageItem>]) -> Void,
        failing failureBlock: @escaping (Error) -> Void
    ) {
        addObserver(
            observer,
            deliverOn: queue,
            executing: updateBlock,
            failing: failureBlock,
            options: .substrateSource()
        )
    }
}
