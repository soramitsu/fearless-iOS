@testable import fearless
import Foundation
import SSFRuntimeCodingService
import SSFUtils

// The async storage seam returns JSON-decoded runtime values. Real discovery,
// key construction, private model decoding and snapshot mapping remain in the app.
actor DemeterSnapshotStorage: AsyncStorageRequestFactory {
    struct Entry {
        let key: Data
        let json: Data?
    }

    private var entries: [String: [Entry]] = [:]
    private var failures: [String: Error] = [:]
    private(set) var keys: [String: [Data]] = [:]
    private(set) var accounts: [Data] = []
    private(set) var requests: [String] = []

    func put(_ path: String, key: Data, value: Any?) throws {
        let json = try value
            .map { try JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed) }
        entries[path, default: []].append(Entry(key: key, json: json))
    }

    func fail(_ path: String, error: Error) { failures[path] = error }

    private func response<T: Decodable>(_ path: fearless.StorageCodingPath) throws -> [StorageResponse<T>] {
        requests.append(path.itemName)
        if let failure = failures[path.itemName] { throw failure }
        return try entries[path.itemName, default: []].map { entry in
            let value = try entry.json.map { try JSONDecoder().decode(T.self, from: $0) }
            return StorageResponse(key: entry.key, data: entry.json, value: value)
        }
    }

    func queryItems<T: Decodable>(
        engine _: JSONRPCEngine, keyParams: [any Encodable], factory _: RuntimeCoderFactoryProtocol,
        storagePath: fearless.StorageCodingPath, at _: Data?
    ) async throws -> [StorageResponse<T>] {
        accounts = keyParams.compactMap { $0 as? Data }
        return try response(storagePath)
    }

    func queryItemsByPrefix<T: Decodable>(
        engine _: JSONRPCEngine, keys: [Data], factory _: RuntimeCoderFactoryProtocol,
        storagePath: fearless.StorageCodingPath, at _: Data?
    ) async throws -> [StorageResponse<T>] {
        self.keys[storagePath.itemName] = keys
        return try response(storagePath)
    }

    func queryItems<T: Decodable>(
        engine _: JSONRPCEngine, keys _: [Data], factory _: RuntimeCoderFactoryProtocol,
        storagePath _: fearless.StorageCodingPath, at _: Data?
    ) async throws -> [StorageResponse<T>] { throw unsupported() }

    func queryItems<T: Decodable>(
        engine _: JSONRPCEngine, keyParams _: [[[any NMapKeyParamProtocol]]],
        factory _: RuntimeCoderFactoryProtocol,
        storagePath: fearless.StorageCodingPath, at _: Data?
    ) async throws -> [StorageResponse<T>] { try response(storagePath) }

    // Required by AsyncStorageRequestFactory.
    // swiftlint:disable:next function_parameter_count
    func queryChildItem<T: Decodable>(
        engine _: JSONRPCEngine, storageKeyParam _: Data, childKeyParam _: Data,
        factory _: RuntimeCoderFactoryProtocol, mapper _: DynamicScaleDecodable, at _: Data?
    ) async throws -> ChildStorageResponse<T> { throw unsupported() }

    func queryItemsByPrefix<T: Decodable>(
        engine _: JSONRPCEngine, keyParams _: [any Encodable], factory _: RuntimeCoderFactoryProtocol,
        storagePath _: fearless.StorageCodingPath, at _: Data?
    ) async throws -> [StorageResponse<T>] { throw unsupported() }

    func queryWorkersResult(
        for _: [Data], at _: Data?, engine _: JSONRPCEngine
    ) async throws -> [[StorageUpdate]] { throw unsupported() }

    private func unsupported() -> NSError { NSError(domain: "unexpected demeter storage request", code: 1) }
}
