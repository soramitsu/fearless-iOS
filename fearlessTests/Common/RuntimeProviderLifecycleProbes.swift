@testable import fearless
import Foundation
import RobinHood
import SSFRuntimeCodingService

final class RuntimeSnapshotFactoryProbe: fearless.RuntimeSnapshotFactoryProtocol {
    struct Request {
        let types: Data
        let metadata: fearless.RuntimeMetadataItem
        let paths: [String: [String]]
    }

    private(set) var requests: [Request] = []
    var nextResult: Result<RuntimeSnapshot?, Error> = .success(nil)

    func createRuntimeSnapshotWrapper(
        chainTypes: Data, chainMetadata: fearless.RuntimeMetadataItem,
        usedRuntimePaths: [String: [String]]
    ) -> ClosureOperation<RuntimeSnapshot?> {
        requests.append(Request(types: chainTypes, metadata: chainMetadata, paths: usedRuntimePaths))
        let result = nextResult
        return ClosureOperation { try result.get() }
    }
}

final class RuntimeHotSnapshotFactoryProbe: RuntimeHotBootSnapshotFactoryProtocol {
    private(set) var types: [Data] = []
    private(set) var paths: [[String: [String]]] = []
    var nextResult: Result<RuntimeSnapshot?, Error> = .success(nil)

    func createRuntimeSnapshotWrapper(
        usedRuntimePaths: [String: [String]], chainTypes: Data
    ) -> ClosureOperation<RuntimeSnapshot?> {
        types.append(chainTypes); paths.append(usedRuntimePaths)
        let result = nextResult
        return ClosureOperation { try result.get() }
    }
}

/// Controls delivery after real ClosureOperation work, including an already-produced result
/// whose completion notification arrives after cleanup or a replacement request.
final class RuntimeSnapshotQueueProbe: OperationQueue, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Operation] = []
    private(set) var hadCompletionWhenEnqueued: [Bool] = []
    var completesSynchronously = false
    var onEnqueue: (() -> Void)?

    var submitted: [Operation] {
        lock.lock(); defer { lock.unlock() }; return values
    }

    override func addOperation(_ operation: Operation) {
        lock.lock()
        values.append(operation)
        hadCompletionWhenEnqueued.append(operation.completionBlock != nil)
        let notify = onEnqueue
        lock.unlock()
        notify?()
        if completesSynchronously {
            operation.main()
            operation.completionBlock?()
        }
    }

    func finishWork(at index: Int) -> (() -> Void)? {
        let operation = submitted[index]
        operation.main()
        return operation.completionBlock
    }

    func complete(at index: Int) {
        finishWork(at: index)?()
    }
}

final class RuntimeSnapshotEventProbe: EventCenterProtocol {
    private let lock = NSLock()
    private var values: [RuntimeSnapshotReady] = []
    private(set) weak var observer: EventVisitorProtocol?
    private(set) var observerQueue: DispatchQueue?
    private var handler: (() -> Void)?
    var onReady: (() -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return handler }
        set { lock.lock(); defer { lock.unlock() }; handler = newValue }
    }

    var events: [RuntimeSnapshotReady] {
        lock.lock(); defer { lock.unlock() }; return values
    }

    func notify(with event: EventProtocol) {
        guard let event = event as? RuntimeSnapshotReady else { return }
        lock.lock(); values.append(event); let callback = handler; lock.unlock()
        callback?()
    }

    func add(observer: EventVisitorProtocol, dispatchIn queue: DispatchQueue?) {
        self.observer = observer; observerQueue = queue
    }

    func remove(observer _: EventVisitorProtocol) {}
}
