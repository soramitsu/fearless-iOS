import Foundation
import RobinHood
import SSFRuntimeCodingService
import SSFUtils
@testable import fearless

enum StorageContractError: Error, Equatable { case keys, coder, transport, mapper }

final class StorageContractEngine: JSONRPCEngine {
    struct Request {
        let method: String
        let parameters: [Any]
    }
    var connectionName: String?
    var url: URL?
    var pendingEngineRequests: [JSONRPCRequest] { [] }
    var values: [String: Data] = [:]
    var childValue: Any = NSNull()
    var failureMethod: String?
    var reverseChanges = false
    var malformedPrefixKey = false
    private let lock = NSLock()
    private var sequence: UInt16 = 0
    private var recorded: [Request] = []
    var requests: [Request] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func callMethod<P: Codable, T: Decodable>(
        _ method: String, params: P?, options _: JSONRPCOptions,
        completion: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        let id = generateRequestId()
        do {
            let encoded = try JSONEncoder().encode(params)
            let arguments = try JSONSerialization.jsonObject(with: encoded) as? [Any] ?? []
            lock.lock(); recorded.append(Request(method: method, parameters: arguments)); lock.unlock()
            if method == failureMethod { throw StorageContractError.transport }
            let response: Any
            switch method {
            case "state_queryStorageAt":
                guard let keys = arguments.first as? [String] else { throw StorageContractError.keys }
                var changes: [[Any]] = keys.map {
                    [$0, values[$0].map { $0.toHex(includePrefix: true) as Any } ?? NSNull()]
                }
                if reverseChanges { changes.reverse() }
                response = [["block": "0x00", "changes": changes]]
            case "state_getKeysPaged":
                guard let prefix = arguments.first as? String,
                      arguments.count >= 2, let limit = arguments[1] as? Int else {
                    throw StorageContractError.keys
                }
                let offset = arguments.count > 2 ? arguments[2] as? String : nil
                response = malformedPrefixKey ? ["invalid-hex"] : Array(values.keys.sorted().filter { key in
                    key.hasPrefix(prefix) && (offset.map { key > $0 } ?? true)
                }.prefix(limit))
            case "childstate_getStorage":
                response = childValue
            default:
                throw StorageContractError.transport
            }
            let bytes = try JSONSerialization.data(withJSONObject: response, options: [.fragmentsAllowed])
            completion?(.success(try JSONDecoder().decode(T.self, from: bytes)))
        } catch { completion?(.failure(error)) }
        return id
    }

    func generateRequestId() -> UInt16 {
        lock.lock(); defer { lock.unlock() }
        sequence &+= 1
        return sequence
    }
    func subscribe<P: Codable, T: Decodable>(
        _: String, params _: P?, updateClosure _: @escaping (T) -> Void,
        failureClosure: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        failureClosure(JSONRPCEngineError.clientCancelled, true)
        return generateRequestId()
    }
    func cancelForIdentifier(_: UInt16) {}
    func addSubscription(_: JSONRPCSubscribing) {}
    func reconnect(url: URL) { self.url = url }
    func connectIfNeeded() {}
    func disconnectIfNeeded() {}
    func unsubsribe(_: UInt16) throws {}
}

final class StorageContractFixture {
    let engine = StorageContractEngine()
    let manager: OperationManager
    let coder: RuntimeCoderFactoryProtocol
    let path = fearless.StorageCodingPath.erasStakers
    let child = Data([0xca, 0xfe])
    let key = Data([0x01, 0x02])
    let block = Data(repeating: 0x77, count: 32)
    var factory: StorageRequestFactory {
        StorageRequestFactory(remoteFactory: StorageKeyFactory(), operationManager: manager)
    }

    init(operationQueue: OperationQueue = OperationQueue()) throws {
        manager = OperationManager(operationQueue: operationQueue)
        let metadata = try RuntimeMetadata.v1(
            modules: [.init(name: "Staking", storage: .init(prefix: "Staking", entries: [
                .init(name: "ErasStakers", modifier: .optional,
                      type: .map(MapEntry(hasher: .twox64Concat, key: "u32", value: "u32", unused: false)),
                      defaultValue: Data(), documentation: [])
            ]), calls: nil, events: nil, constants: [], errors: [], index: 1)],
            extrinsic: .init(version: 4, signedExtensions: [])
        )
        let definitions = Data("{\"types\":{}}".utf8)
        let catalog = try TypeRegistryCatalog.createFromTypeDefinition(
            definitions, runtimeMetadata: metadata, usedRuntimePaths: [:]
        )
        coder = StorageContractCoder(catalog: catalog, metadata: metadata)
    }

    static func key(_ index: Int, prefix: UInt8 = 0xa1) -> Data {
        Data([prefix, UInt8((index >> 8) & 255), UInt8(index & 255)])
    }

    static func encoded(_ number: UInt32) -> Data {
        Data((0 ..< 4).map { UInt8((number >> ($0 * 8)) & 255) })
    }

    func put(_ key: Data, value: UInt32) {
        engine.values[key.toHex(includePrefix: true)] = Self.encoded(value)
    }

    func raw(_ keys: [Data], at block: Data? = nil) -> CompoundOperationWrapper<[StorageResponse<StringCodable<UInt32>>]> {
        factory.queryItems(engine: engine, keys: { keys }, factory: { self.coder }, storagePath: path, at: block)
    }

    func prefix(_ keys: [Data], at block: Data? = nil) -> CompoundOperationWrapper<[StorageResponse<StringCodable<UInt32>>]> {
        factory.queryItemsByPrefix(engine: engine, keys: { keys }, factory: { self.coder }, storagePath: path, at: block)
    }

    func childQuery(at block: Data? = nil, mapper: DynamicScaleDecodable = StorageContractMapper()) -> CompoundOperationWrapper<ChildStorageResponse<StringCodable<UInt32>>> {
        factory.queryChildItem(engine: engine, storageKeyParam: { self.key }, childKeyParam: { self.child },
                               factory: { self.coder }, mapper: mapper, at: block)
    }
}

struct StorageContractMapper: DynamicScaleDecodable {
    var fails = false
    func accept(decoder: DynamicScaleDecoding) throws -> JSON {
        if fails { throw StorageContractError.mapper }
        return try decoder.read(type: "u32")
    }
}

private final class StorageContractCoder: RuntimeCoderFactoryProtocol {
    let specVersion: UInt32 = 1
    let txVersion: UInt32 = 1
    let metadata: RuntimeMetadata
    private let catalog: TypeRegistryCatalogProtocol
    init(catalog: TypeRegistryCatalogProtocol, metadata: RuntimeMetadata) {
        self.catalog = catalog
        self.metadata = metadata
    }
    func createEncoder() -> DynamicScaleEncoding {
        DynamicScaleEncoder(registry: catalog, version: UInt64(specVersion))
    }
    func createDecoder(from data: Data) throws -> DynamicScaleDecoding {
        try DynamicScaleDecoder(data: data, registry: catalog, version: UInt64(specVersion))
    }
}
