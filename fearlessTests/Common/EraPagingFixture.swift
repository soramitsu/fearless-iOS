import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
@testable import fearless

final class EraPagingEngine: JSONRPCEngine {
    var connectionName: String?
    var url: URL?
    var pendingEngineRequests: [JSONRPCRequest] { [] }
    private let lock = NSLock()
    private var identifier: UInt16 = 0
    private var requestedKeys: [String] = []
    private var values: [String: Data] = [:]
    var failedPrefix: String?
    typealias ValueRequestHandler = ([String], String?, @escaping (Result<Void, Error>) -> Void) -> Void
    private var valueHandler: ValueRequestHandler?
    var onValueRequest: ValueRequestHandler? {
        get { lock.lock(); defer { lock.unlock() }; return valueHandler }
        set { lock.lock(); defer { lock.unlock() }; valueHandler = newValue }
    }

    func put(key: Data, value: Any) throws {
        let data = try JSONSerialization.data(withJSONObject: value)
        lock.lock(); defer { lock.unlock() }; values[key.toHex(includePrefix: true)] = data
    }

    var keys: [String] { lock.lock(); defer { lock.unlock() }; return requestedKeys }

    func callMethod<P: Codable, T: Decodable>(
        _ method: String, params: P?, options _: JSONRPCOptions,
        completion: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        let id = generateRequestId()
        do {
            let encoded = try JSONEncoder().encode(params)
            let parameters = try JSONSerialization.jsonObject(with: encoded) as? [Any]
            let response: Any
            lock.lock()
            let stored = values
            lock.unlock()
            if method == "state_getKeysPaged", let key = parameters?.first as? String {
                lock.lock(); requestedKeys.append(key); lock.unlock()
                if let failedPrefix, key.hasPrefix(failedPrefix) { throw CommonError.internal }
                response = stored.keys.filter { $0.hasPrefix(key) }.sorted()
            } else if method == "state_queryStorageAt", let keys = parameters?.first as? [String] {
                let changes: [[Any]] = keys.map { key in
                    [key, stored[key].map { $0.toHex(includePrefix: true) as Any } ?? NSNull()]
                }
                response = [["block": "0x00", "changes": changes]]
            } else { throw CommonError.internal }
            let responseData = try JSONSerialization.data(withJSONObject: response)
            if method == "state_queryStorageAt", let keys = parameters?.first as? [String],
               let handler = onValueRequest {
                let block = parameters.flatMap { $0.count > 1 ? $0[1] as? String : nil }
                handler(keys, block) { result in
                    completion?(result.flatMap { _ in
                        Result { try JSONDecoder().decode(T.self, from: responseData) }
                    })
                }
            } else {
                completion?(.success(try JSONDecoder().decode(T.self, from: responseData)))
            }
        } catch { completion?(.failure(error)) }
        return id
    }

    func subscribe<P: Codable, T: Decodable>(
        _: String, params _: P?, updateClosure _: @escaping (T) -> Void,
        failureClosure: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        failureClosure(JSONRPCEngineError.clientCancelled, true)
        return generateRequestId()
    }

    func generateRequestId() -> UInt16 {
        lock.lock(); defer { lock.unlock() }
        identifier &+= 1
        return identifier
    }

    func cancelForIdentifier(_: UInt16) {}
    func addSubscription(_: JSONRPCSubscribing) {}
    func reconnect(url: URL) { self.url = url }
    func connectIfNeeded() {}
    func disconnectIfNeeded() {}
    func unsubsribe(_: UInt16) throws {}
}

final class EraPagingRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    let engine = EraPagingEngine()
    let runtime: EraPagingRuntime
    var hasRuntime = true
    var hasConnection = true
    init(includeLegacyEntry: Bool) throws {
        let paths = ["ErasStakersOverview", "ErasStakersPaged", "Validators"] +
            (includeLegacyEntry ? ["ErasStakers"] : [])
        runtime = try EraPagingRuntime(paths: paths)
    }

    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? { hasRuntime ?
        runtime :
        nil
    }

    override func getConnection(for _: ChainModel.Id) -> JSONRPCEngine? { hasConnection ? engine : nil }
}

final class EraPagingFixture {
    let chain = PolkaswapContractFixture().chain
    let facade = SubstrateStorageTestFacade()
    let manager = OperationManager()
    let logger = EraPagingLogger()
    let registry: EraPagingRegistry
    let service: EraValidatorService
    init(includeLegacyEntry: Bool = true) throws {
        registry = try EraPagingRegistry(includeLegacyEntry: includeLegacyEntry)
        service = EraValidatorService(
            chain: chain, storageFacade: facade,
            providerFactory: EraServiceProviderFixture(facade: facade, manager: manager),
            operationManager: manager, eventCenter: EventCenterProtocolStub(), chainRegistry: registry,
            logger: logger
        )
    }
}
