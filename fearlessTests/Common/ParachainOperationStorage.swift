@testable import fearless
import RobinHood
import SSFRuntimeCodingService
import SSFUtils

final class ParachainOperationStorage: StorageRequestFactoryProtocol {
    struct Entry {
        let key: Data
        let json: Data?
    }

    var entries: [String: [Entry]] = [:]
    var failure: Error?
    private(set) var requestedPaths: [fearless.StorageCodingPath] = []
    private(set) var accountParameters: [Data] = []
    private(set) var roundParameter: UInt32?
    private(set) var snapshotAccount: Data?

    func put(_ path: fearless.StorageCodingPath, key: Data = Data(), value: Any?) throws {
        let json = try value.map { try JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed) }
        entries[path.itemName, default: []].append(Entry(key: key, json: json))
    }

    private func query<T: Decodable>(
        path: fearless.StorageCodingPath,
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        prepare: @escaping () throws -> Void
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> {
        CompoundOperationWrapper(targetOperation: ClosureOperation {
            _ = try factory()
            try prepare()
            self.requestedPaths.append(path)
            if let failure = self.failure { throw failure }
            return try self.entries[path.itemName, default: []].map { entry in
                let value = try entry.json.map { try JSONDecoder().decode(T.self, from: $0) }
                return StorageResponse(key: entry.key, data: entry.json, value: value)
            }
        })
    }

    func queryItems<K: Encodable, T: Decodable>(
        engine _: JSONRPCEngine, keyParams: @escaping () throws -> [K],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> {
        query(path: storagePath, factory: factory) {
            self.accountParameters = try keyParams() as? [Data] ?? []
        }
    }

    func queryItems<T: Decodable>(
        engine _: JSONRPCEngine, keys: @escaping () throws -> [Data],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> {
        query(path: storagePath, factory: factory) { _ = try keys() }
    }

    func queryItems<T: Decodable>(
        engine _: JSONRPCEngine, keyParams: @escaping () throws -> [[NMapKeyParamProtocol]],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> {
        query(path: storagePath, factory: factory) {
            let parameters = try keyParams()
            self.roundParameter = (parameters.first?.first as? NMapKeyParam<UInt32>)?.value
            self.snapshotAccount = (parameters.last?.first as? NMapKeyParam<Data>)?.value
        }
    }

    // Required by StorageRequestFactoryProtocol.
    // swiftlint:disable:next function_parameter_count
    func queryItems<K1: Encodable, K2: Encodable, T: Decodable>(
        engine _: JSONRPCEngine, keyParams1 _: @escaping () throws -> [K1],
        keyParams2 _: @escaping () throws -> [K2], factory _: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath _: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> { .createWithError(unsupported()) }

    // Required by StorageRequestFactoryProtocol.
    // swiftlint:disable:next function_parameter_count
    func queryChildItem<T: Decodable>(
        engine _: JSONRPCEngine, storageKeyParam _: @escaping () throws -> Data,
        childKeyParam _: @escaping () throws -> Data, factory _: @escaping () throws -> RuntimeCoderFactoryProtocol,
        mapper _: DynamicScaleDecodable, at _: Data?
    ) -> CompoundOperationWrapper<ChildStorageResponse<T>> { .createWithError(unsupported()) }

    func queryItemsByPrefix<T: Decodable>(
        engine _: JSONRPCEngine, keys _: @escaping () throws -> [Data],
        factory _: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath _: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> { .createWithError(unsupported()) }

    private func unsupported() -> NSError { NSError(domain: "unexpected storage request", code: 1) }
}
