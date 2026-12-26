import Foundation
import RobinHood
import SSFUtils

final class StorageSubscriptionContainer {
    let children: [StorageChildSubscribing]
    let engine: JSONRPCEngine
    let logger: LoggerProtocol

    private var subscriptionId: UInt16?

    init(
        engine: JSONRPCEngine,
        children: [StorageChildSubscribing],
        logger: LoggerProtocol
    ) throws {
        self.children = children
        self.engine = engine
        self.logger = logger

        try subscribe()
    }

    deinit {
        unsubscribe()
    }

    private func subscribe() throws {
        do {
            let storageKeys = children.map { $0.remoteStorageKey.toHex(includePrefix: true) }

            let updateClosure: (StorageSubscriptionUpdate) -> Void = { [weak self] update in
                self?.handleUpdate(update.params.result)
            }

            let failureClosure: (Error, Bool) -> Void = { [weak self] error, unsubscribed in
                self?.logger.error("Did receive subscription error: \(error) \(unsubscribed)")
            }

            subscriptionId = try engine.subscribe(
                RPCMethod.storageSubscribe,
                params: [storageKeys],
                updateClosure: updateClosure,
                failureClosure: failureClosure
            )
        } catch {
            logger.error("Can't subscribe to storage: \(error)")
            throw error
        }
    }

    private func unsubscribe() {
        guard let identifier = subscriptionId else {
            return
        }

        subscriptionId = nil

        // cancelForIdentifier only withdraws an unanswered request; an established
        // subscription keeps running on the node until it is unsubscribed.
        do {
            try engine.unsubsribe(identifier)
        } catch {
            logger.error("Can't unsubscribe from storage: \(error)")
        }
    }

    private func handleUpdate(_ update: StorageUpdate) {
        let updateData = StorageUpdateData(update: update)

        for change in updateData.changes {
            let childrenToNotify = children.filter {
                $0.remoteStorageKey == change.key
            }

            childrenToNotify.forEach {
                $0.processUpdate(change.value, blockHash: updateData.blockHash)
            }
        }
    }
}
