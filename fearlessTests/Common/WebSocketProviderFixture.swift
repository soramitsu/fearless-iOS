import Foundation
import RobinHood
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

final class ProviderContractTrigger: DataProviderTriggerProtocol, DataProviderTriggerDelegate {
    weak var delegate: DataProviderTriggerDelegate?
    private let lock = NSLock()
    private var count = 0
    var onTrigger: (() -> Void)?
    var notifications: Int {
        lock.lock(); defer { lock.unlock() }; return count
    }

    init() {
        delegate = self
    }

    func receive(event _: DataProviderEvent) {}
    func didTrigger() {
        lock.lock()
        count += 1
        let callback = onTrigger
        lock.unlock()
        callback?()
    }
}

final class ProviderContractEngine: JSONRPCEngine {
    enum Mode { case normal, throwsError, immediateFailure, immediateValue }
    var mode = Mode.normal
    var connectionName: String?
    var url: URL?
    var pendingEngineRequests: [JSONRPCRequest] {
        []
    }

    let entered = XCTestExpectation(description: "Storage subscription reached native engine boundary")
    let returned = XCTestExpectation(description: "Storage subscription returned from engine boundary")
    private let lock = NSLock()
    private var receive: ((Data) throws -> Void)?
    private var fail: ((Error, Bool) -> Void)?
    private var requests: [(String, [[String]])] = []
    private var cancelled: [UInt16] = []
    var calls: [(String, [[String]])] {
        lock.lock(); defer { lock.unlock() }; return requests
    }

    var cancellations: [UInt16] {
        lock.lock(); defer { lock.unlock() }; return cancelled
    }

    func callMethod<P: Codable, T: Decodable>(
        _: String, params _: P?, options _: JSONRPCOptions, completion _: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        throw RemoteContractError.unexpectedCall
    }

    func subscribe<P: Codable, T: Decodable>(
        _ method: String, params: P?, updateClosure: @escaping (T) -> Void,
        failureClosure: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        lock.lock()
        requests.append((method, params as? [[String]] ?? []))
        receive = { try updateClosure(JSONDecoder().decode(T.self, from: $0)) }
        fail = failureClosure
        lock.unlock()
        entered.fulfill()
        defer { returned.fulfill() }
        switch mode {
        case .normal: break
        case .throwsError: throw RemoteContractError.subscription
        case .immediateFailure: failureClosure(RemoteContractError.subscription, false)
        case .immediateValue: try emit([["0xaabb", "0x07000000"]])
        }
        return 73
    }

    func emit(_ changes: [[String?]]) throws {
        lock.lock()
        let callback = receive
        lock.unlock()
        let message: [String: Any] = ["jsonrpc": "2.0", "method": "state_storage", "params": [
            "subscription": "73", "result": ["block": "0x0102", "changes": changes.map {
                $0.map { $0 as Any? ?? NSNull() }
            }]
        ]]
        try callback?(JSONSerialization.data(withJSONObject: message))
    }

    func emitFailure() {
        lock.lock()
        let callback = fail
        lock.unlock()
        callback?(RemoteContractError.subscription, false)
    }

    func cancelForIdentifier(_ identifier: UInt16) {
        lock.lock(); cancelled.append(identifier); lock.unlock()
    }

    func generateRequestId() -> UInt16 {
        73
    }

    func addSubscription(_: JSONRPCSubscribing) {}
    func reconnect(url: URL) {
        self.url = url
    }

    func connectIfNeeded() {}
    func disconnectIfNeeded() {}
    func unsubsribe(_ identifier: UInt16) throws {
        cancelForIdentifier(identifier)
    }
}

@MainActor
final class WebSocketProviderFixture {
    let runtime: RemoteContractRuntime
    let engine = ProviderContractEngine()
    let trigger = ProviderContractTrigger()
    let queue = OperationQueue()
    let key = Data([0xAA, 0xBB])
    var source: WebSocketProviderSource<String>?

    init() throws {
        runtime = try RemoteContractRuntime()
        queue.maxConcurrentOperationCount = 2
        queue.isSuspended = true
    }

    func make(keys: [Data]? = nil, closureError: Error? = nil, operationError: Error? = nil) {
        let selected = keys ?? [key]
        source = WebSocketProviderSource(
            itemIdentifier: "current-block", codingPath: .blockNumber,
            keyOperationClosure: { factory in
                if let closureError {
                    throw closureError
                }
                return ClosureOperation {
                    _ = try factory()
                    if let operationError {
                        throw operationError
                    }
                    return selected
                }
            }, runtimeService: runtime, engine: engine, trigger: trigger,
            operationManager: OperationManager(operationQueue: queue)
        )
    }

    func start(in test: XCTestCase) async {
        queue.isSuspended = false
        await test.fulfillment(of: [engine.returned], timeout: 3)
        _ = source?.fetchOperation(by: "subscription-barrier")
    }

    func read(_ wrapper: CompoundOperationWrapper<ChainStorageDecodedItem<String>?>, in test: XCTestCase) async throws -> ChainStorageDecodedItem<String>? {
        let done = XCTestExpectation(description: "Native storage decode graph completed")
        wrapper.targetOperation.completionBlock = { done.fulfill() }
        queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        await test.fulfillment(of: [done], timeout: 3)
        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func value(in test: XCTestCase, id: String = "current-block") async throws -> ChainStorageDecodedItem<String>? {
        let provider = try XCTUnwrap(source)
        return try await read(provider.fetchOperation(by: id), in: test)
    }
}
