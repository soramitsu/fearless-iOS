@testable import fearless
import Foundation
import SSFUtils

final class PoolOperationEngine: JSONRPCEngine {
    var connectionName: String?
    var url: URL?
    var pendingEngineRequests: [JSONRPCRequest] { [] }
    var response: String?
    var failure: Error?
    private(set) var method: String?
    private(set) var parameters: [String]?
    private var identifier: UInt16 = 0

    func callMethod<P: Codable, T: Decodable>(
        _ method: String, params: P?, options _: JSONRPCOptions,
        completion closure: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        self.method = method
        parameters = params as? [String]
        do {
            if let failure = failure { throw failure }
            let data = try JSONEncoder().encode(response)
            closure?(.success(try JSONDecoder().decode(T.self, from: data)))
        } catch { closure?(.failure(error)) }
        return generateRequestId()
    }

    func subscribe<P: Codable, T: Decodable>(
        _: String, params _: P?, updateClosure _: @escaping (T) -> Void,
        failureClosure: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        failureClosure(JSONRPCEngineError.clientCancelled, true)
        return generateRequestId()
    }

    func cancelForIdentifier(_: UInt16) {}
    func generateRequestId() -> UInt16 { identifier &+= 1; return identifier }
    func addSubscription(_: JSONRPCSubscribing) {}
    func reconnect(url: URL) { self.url = url }
    func connectIfNeeded() {}
    func disconnectIfNeeded() {}
    func unsubsribe(_: UInt16) throws {}
}
