import Foundation
import SSFUtils
@testable import fearless

final class RemoteContractEngine: JSONRPCEngine {
    struct Request {
        let identifier: UInt16
        let method: String
        let keys: [[String]]
    }

    private struct Callback {
        let receive: (Data) throws -> Void
        let fail: (Error, Bool) -> Void
    }

    var connectionName: String?
    var url: URL?
    var pendingEngineRequests: [JSONRPCRequest] { [] }
    var subscribeError: Error?
    var onCancel: (() -> Void)?
    private let lock = NSLock()
    private var nextId: UInt16 = 0
    private var recorded: [Request] = []
    private var callbacks: [UInt16: Callback] = [:]
    private var active: Set<UInt16> = []
    private var cancelled: [UInt16] = []
    var requests: [Request] { lock.lock(); defer { lock.unlock() }; return recorded }
    var activeIds: Set<UInt16> { lock.lock(); defer { lock.unlock() }; return active }
    var cancellations: [UInt16] { lock.lock(); defer { lock.unlock() }; return cancelled }

    func callMethod<P: Codable, T: Decodable>(
        _: String, params _: P?, options _: JSONRPCOptions, completion _: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 { throw RemoteContractError.unexpectedCall }

    func subscribe<P: Codable, T: Decodable>(
        _ method: String, params: P?, updateClosure: @escaping (T) -> Void,
        failureClosure: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        lock.lock()
        defer { lock.unlock() }
        if let error = subscribeError { throw error }
        nextId += 1
        let request = Request(identifier: nextId, method: method, keys: params as? [[String]] ?? [])
        recorded.append(request)
        callbacks[nextId] = Callback(receive: { data in
            updateClosure(try JSONDecoder().decode(T.self, from: data))
        }, fail: failureClosure)
        active.insert(nextId)
        return nextId
    }

    func cancelForIdentifier(_ identifier: UInt16) {
        lock.lock()
        active.remove(identifier)
        cancelled.append(identifier)
        let callback = onCancel
        lock.unlock()
        callback?()
    }

    func emit(_ changes: [[String?]], to identifier: UInt16, block: String? = "0xaabb") throws {
        lock.lock()
        let callback = callbacks[identifier]
        lock.unlock()
        let result: [String: Any] = ["block": block as Any? ?? NSNull(),
                                     "changes": changes.map { $0.map { $0 as Any? ?? NSNull() } }]
        let message: [String: Any] = ["jsonrpc": "2.0", "method": "state_storage",
                                      "params": ["subscription": "\(identifier)", "result": result]]
        let data = try JSONSerialization.data(withJSONObject: message)
        try callback?.receive(data)
    }

    func fail(_ identifier: UInt16, unsubscribed: Bool) {
        lock.lock()
        let callback = callbacks[identifier]
        lock.unlock()
        callback?.fail(RemoteContractError.subscription, unsubscribed)
    }

    func generateRequestId() -> UInt16 { lock.lock(); defer { lock.unlock() }; nextId += 1; return nextId }
    func addSubscription(_: JSONRPCSubscribing) {}
    func reconnect(url: URL) { self.url = url }
    func connectIfNeeded() {}
    func disconnectIfNeeded() {}
    func unsubsribe(_ identifier: UInt16) throws { cancelForIdentifier(identifier) }
    func close() { lock.lock(); callbacks.removeAll(); active.removeAll(); onCancel = nil; lock.unlock() }
}
