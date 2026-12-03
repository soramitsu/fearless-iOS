import CoreData
import Foundation
import RobinHood

enum ChainStorageObservationError: Error {
    case missingContext
    case duplicateStorageKey
}

/// Observes one key on the service's writer context. Only immutable values leave that context.
final class CoreDataChainStorageProvider: ChainStorageProviderProtocol {
    private final class Observation {
        weak var owner: AnyObject?
        let identity: ObjectIdentifier
        let deliveryQueue: DispatchQueue
        let update: ([DataProviderChange<ChainStorageItem>]) -> Void
        let failure: (Error) -> Void
        var token: NSObjectProtocol?
        weak var context: NSManagedObjectContext?
        var failed = false
        var value: ChainStorageItem?

        init(
            owner: AnyObject,
            queue: DispatchQueue,
            update: @escaping ([DataProviderChange<ChainStorageItem>]) -> Void,
            failure: @escaping (Error) -> Void
        ) {
            self.owner = owner
            identity = ObjectIdentifier(owner)
            deliveryQueue = DispatchQueue(label: "jp.co.fearless.storage.delivery.\(UUID())", target: queue)
            self.update = update
            self.failure = failure
        }
    }

    private let key: String
    private let service: CoreDataServiceProtocol
    private let mapper: AnyCoreDataMapper<ChainStorageItem, CDChainStorageItem>
    private let processingQueue: DispatchQueue
    private let lock = NSLock()
    private var observations: [ObjectIdentifier: Observation] = [:]

    /// The optional publication queue must be serial, just like the default queue.
    init(
        key: String,
        service: CoreDataServiceProtocol,
        mapper: AnyCoreDataMapper<ChainStorageItem, CDChainStorageItem>,
        processingQueue: DispatchQueue? = nil
    ) {
        self.key = key
        self.service = service
        self.mapper = mapper
        self.processingQueue = processingQueue ?? DispatchQueue(label: "jp.co.fearless.storage.observation.\(UUID())")
    }

    deinit {
        observations.values.compactMap(\.token).forEach { NotificationCenter.default.removeObserver($0) }
    }

    func addObserver(
        _ observer: AnyObject,
        deliverOn queue: DispatchQueue,
        executing updateBlock: @escaping ([DataProviderChange<ChainStorageItem>]) -> Void,
        failing failureBlock: @escaping (Error) -> Void
    ) {
        lock.lock()
        let abandonedTokens = discardDeadObservers()
        if let existing = observations[ObjectIdentifier(observer)] {
            queue.async { [weak self, weak existing] in
                guard let self, let existing else { return }
                self.lock.lock()
                let current = self.isCurrent(existing)
                self.lock.unlock()
                if current {
                    failureBlock(DataProviderError.observerAlreadyAdded)
                }
            }
            lock.unlock()
            abandonedTokens.forEach { NotificationCenter.default.removeObserver($0) }
            return
        }
        let observation = Observation(owner: observer, queue: queue, update: updateBlock, failure: failureBlock)
        observations[observation.identity] = observation
        lock.unlock()
        abandonedTokens.forEach { NotificationCenter.default.removeObserver($0) }

        service.performAsync { [weak self, weak observation] context, error in
            guard let self, let observation else { return }
            self.prepare(observation, context: context, error: error)
        }
    }

    func removeObserver(_ observer: AnyObject) {
        lock.lock()
        let token = observations.removeValue(forKey: ObjectIdentifier(observer))?.token
        let abandonedTokens = discardDeadObservers()
        lock.unlock()
        if let token {
            NotificationCenter.default.removeObserver(token)
        }
        abandonedTokens.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Record identity, rather than owner identity alone, rejects old queued work after remove/readd.
    /// These state helpers are called only with the lock held.
    private func isCurrent(_ observation: Observation) -> Bool {
        observations[observation.identity] === observation && observation.owner != nil && !observation.failed
    }

    private func discardDeadObservers() -> [NSObjectProtocol] {
        let dead = observations.values.filter { $0.owner == nil }
        dead.forEach { observations.removeValue(forKey: $0.identity) }
        return dead.compactMap(\.token)
    }

    private func readValue(in context: NSManagedObjectContext) throws -> ChainStorageItem? {
        let request = NSFetchRequest<CDChainStorageItem>(entityName: "CDChainStorageItem")
        request.predicate = NSPredicate.filterStorageItemsBy(identifier: key)
        request.fetchLimit = 2
        let entities = try context.fetch(request)
        guard entities.count <= 1 else { throw ChainStorageObservationError.duplicateStorageKey }
        return try entities.first.map { try mapper.transform(entity: $0) }
    }

    private func prepare(_ observation: Observation, context: NSManagedObjectContext?, error: Error?) {
        lock.lock()
        guard isCurrent(observation) else {
            lock.unlock()
            return
        }
        do {
            if let error {
                throw error
            }
            guard let context else {
                throw ChainStorageObservationError.missingContext
            }
            observation.context = context
            observation.token = NotificationCenter.default.addObserver(
                forName: .NSManagedObjectContextDidSave, object: context, queue: nil
            ) { [weak self, weak observation] notification in
                guard let self, let observation else { return }
                self.didSave(notification, for: observation)
            }
            let value = try readValue(in: context)
            // Registration, read, and enqueue are one context operation. No same-context save
            // can occur between them, even when other observers are already active.
            processingQueue.async { [weak self, weak observation] in
                guard let self, let observation else { return }
                self.publish(value, initial: true, to: observation)
            }
        } catch {
            fail(error, observation: observation)
        }
        lock.unlock()
    }

    private func didSave(_ notification: Notification, for observation: Observation) {
        guard let context = notification.object as? NSManagedObjectContext else { return }
        lock.lock()
        let abandonedTokens = discardDeadObservers()
        if isCurrent(observation), observation.context === context {
            do {
                // DidSave runs synchronously on the writer context. Reading the exact key also
                // captures deletion without accessing a deleted managed object's properties.
                let value = try readValue(in: context)
                processingQueue.async { [weak self, weak observation] in
                    guard let self, let observation else { return }
                    self.publish(value, initial: false, to: observation)
                }
            } catch {
                fail(error, observation: observation)
            }
        }
        lock.unlock()
        abandonedTokens.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func publish(_ value: ChainStorageItem?, initial: Bool, to observation: Observation) {
        lock.lock()
        let abandonedTokens = discardDeadObservers()
        if isCurrent(observation), initial || observation.value != value {
            let changes: [DataProviderChange<ChainStorageItem>]
            if let value {
                changes = [initial || observation.value == nil ? .insert(newItem: value) : .update(newItem: value)]
            } else {
                changes = initial ? [] : [.delete(deletedIdentifier: key)]
            }
            observation.value = value
            deliver(changes, to: observation)
        }
        lock.unlock()
        abandonedTokens.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// The serial delivery lane preserves order even when the caller's target queue is concurrent.
    private func deliver(_ changes: [DataProviderChange<ChainStorageItem>], to observation: Observation) {
        observation.deliveryQueue.async { [weak self, weak observation] in
            guard let self, let observation else { return }
            self.lock.lock()
            let current = self.isCurrent(observation)
            self.lock.unlock()
            if current {
                observation.update(changes)
            }
        }
    }

    /// A terminal error is delivered once. Removal cancels a pending error; retry is a fresh registration.
    private func fail(_ error: Error, observation: Observation) {
        guard isCurrent(observation) else { return }
        observation.failed = true
        observation.deliveryQueue.async { [weak self, weak observation] in
            guard let self, let observation else { return }
            self.lock.lock()
            let current = self.observations[observation.identity] === observation && observation.owner != nil
            if self.observations[observation.identity] === observation {
                self.observations.removeValue(forKey: observation.identity)
            }
            let token = observation.token
            observation.token = nil
            self.lock.unlock()
            if let token {
                NotificationCenter.default.removeObserver(token)
            }
            if current {
                observation.failure(error)
            }
        }
    }
}
