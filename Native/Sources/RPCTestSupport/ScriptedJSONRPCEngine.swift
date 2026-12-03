import Foundation
import SSFUtils

/// A JSON-RPC engine for tests. It answers from a script instead of a socket and records every
/// request, so a test can play a node (including one that serves another network) and then check
/// what the code under test asked for and what it never sent.
public final class ScriptedJSONRPCEngine: JSONRPCEngine {
    public struct Request: Equatable {
        public let method: String
        /// The request parameters as compact JSON, `null` when there were none.
        public let params: String

        public init(method: String, params: String) {
            self.method = method
            self.params = params
        }
    }

    public enum Reply {
        /// A JSON document, decoded into whatever type the caller asked for.
        case json(String)
        case failure(Error)
    }

    public typealias Script = (Request) -> Reply?

    public var connectionName: String?
    public var url: URL?
    public var pendingEngineRequests: [JSONRPCRequest] { [] }

    private let script: Script
    private let lock = NSLock()
    private var recorded: [Request] = []
    private var lastRequestId: UInt16 = 0

    public init(script: @escaping Script) {
        self.script = script
    }

    public var requests: [Request] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    public func requests(for method: String) -> [Request] {
        requests.filter { $0.method == method }
    }

    public func callMethod<P: Codable, T: Decodable>(
        _ method: String,
        params: P?,
        options _: JSONRPCOptions,
        completion closure: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        let request = Request(method: method, params: Self.json(of: params))

        lock.lock()
        recorded.append(request)
        lastRequestId &+= 1
        let identifier = lastRequestId
        lock.unlock()

        switch script(request) {
        case let .json(document)?:
            do {
                let value = try JSONDecoder().decode(T.self, from: Data(document.utf8))
                closure?(.success(value))
            } catch {
                closure?(.failure(error))
            }
        case let .failure(error)?:
            closure?(.failure(error))
        case nil:
            closure?(.failure(JSONRPCEngineError.emptyResult))
        }

        return identifier
    }

    public func subscribe<P: Codable, T: Decodable>(
        _: String,
        params _: P?,
        updateClosure _: @escaping (T) -> Void,
        failureClosure _: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        throw JSONRPCEngineError.unknownError
    }

    public func cancelForIdentifier(_: UInt16) {}

    public func generateRequestId() -> UInt16 {
        lock.lock()
        defer { lock.unlock() }
        lastRequestId &+= 1
        return lastRequestId
    }

    public func addSubscription(_: JSONRPCSubscribing) {}

    public func connectIfNeeded() {}

    public func disconnectIfNeeded() {}

    public func unsubsribe(_: UInt16) throws {}

    private static func json<P: Encodable>(of params: P?) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        guard let data = try? encoder.encode(params),
              let document = String(data: data, encoding: .utf8) else
        {
            return "null"
        }

        return document
    }
}
