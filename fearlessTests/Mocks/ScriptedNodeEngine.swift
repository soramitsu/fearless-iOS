import Foundation
import SSFUtils

/// A node that serves the chain with the given genesis hash (hex without prefix).
final class ScriptedNodeEngine: JSONRPCEngine {
    struct Request: Equatable {
        let method: String
        let params: String
    }

    var connectionName: String?
    var url: URL?
    var pendingEngineRequests: [JSONRPCRequest] { [] }

    private let genesis: String
    private let lock = NSLock()
    private var recorded: [Request] = []
    private var lastRequestId: UInt16 = 0

    init(genesis: String) {
        self.genesis = genesis
    }

    func requests(for method: String) -> [Request] {
        lock.lock()
        defer { lock.unlock() }
        return recorded.filter { $0.method == method }
    }

    func callMethod<P: Codable, T: Decodable>(
        _ method: String,
        params: P?,
        options _: JSONRPCOptions,
        completion closure: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let document = (try? encoder.encode(params)).flatMap { String(data: $0, encoding: .utf8) }

        lock.lock()
        recorded.append(Request(method: method, params: document ?? "null"))
        lastRequestId &+= 1
        let identifier = lastRequestId
        lock.unlock()

        let answer: String?
        switch method {
        case RPCMethod.getBlockHash:
            answer = "\"0x\(genesis)\""
        case RPCMethod.getExtrinsicNonce:
            answer = "3"
        default:
            answer = nil
        }

        if let answer {
            do {
                closure?(.success(try JSONDecoder().decode(T.self, from: Data(answer.utf8))))
            } catch {
                closure?(.failure(error))
            }
        } else {
            closure?(.failure(JSONRPCEngineError.emptyResult))
        }

        return identifier
    }

    func subscribe<P: Codable, T: Decodable>(
        _: String,
        params _: P?,
        updateClosure _: @escaping (T) -> Void,
        failureClosure _: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        throw JSONRPCEngineError.unknownError
    }

    func cancelForIdentifier(_: UInt16) {}

    func generateRequestId() -> UInt16 {
        lock.lock()
        defer { lock.unlock() }
        lastRequestId &+= 1
        return lastRequestId
    }

    func addSubscription(_: JSONRPCSubscribing) {}
    func connectIfNeeded() {}
    func disconnectIfNeeded() {}
    func unsubsribe(_: UInt16) throws {}
}
