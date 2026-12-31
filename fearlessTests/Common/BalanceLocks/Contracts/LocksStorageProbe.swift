import Foundation
import SSFModels
import SSFUtils
@testable import fearless

enum LocksProbeError: Error, Equatable {
    case storage
    case rewards
    case contribution
    case unexpectedRequest
}

actor LocksStorageProbe: fearless.StorageRequestPerformer {
    private var values: [String: Data] = [:]
    private var ledgers: [Data: Data] = [:]
    private var failures = Set<String>()
    private(set) var requests: [StorageRequest] = []

    func set(_ path: String, json: Any) throws {
        values[path] = try JSONSerialization.data(withJSONObject: json, options: .fragmentsAllowed)
    }

    func setLedger(of controller: Data, json: Any) throws {
        ledgers[controller] = try JSONSerialization.data(withJSONObject: json)
    }

    func fail(_ path: String) { failures.insert(path) }

    func performSingle<T: Decodable>(_ request: StorageRequest) async throws -> T? {
        requests.append(request)
        let path = request.storagePath.moduleName + "." + request.storagePath.itemName
        if failures.contains(path) { throw LocksProbeError.storage }
        let ledger = (request as? StakingLedgerRequest).flatMap { ledgers[$0.accountId] }
        guard let value = ledger ?? values[path] else { return nil }
        return try JSONDecoder().decode(T.self, from: value)
    }

    func performSingle<T: Decodable>(
        _: StorageRequest, withCacheOptions _: CachedStorageRequestTrigger
    ) async -> AsyncThrowingStream<T?, Error> {
        AsyncThrowingStream { $0.finish(throwing: LocksProbeError.unexpectedRequest) }
    }

    func performMultiple<T: Decodable>(_: MultipleRequest) async throws -> [T?] {
        throw LocksProbeError.unexpectedRequest
    }

    func performMultiple<T: Decodable>(
        _: MultipleRequest, withCacheOptions _: CachedStorageRequestTrigger
    ) async -> AsyncThrowingStream<[T?], Error> {
        AsyncThrowingStream { $0.finish(throwing: LocksProbeError.unexpectedRequest) }
    }

    func performPrefix<T: Decodable, K: Decodable & ScaleCodable>(_: PrefixRequest) async throws -> [K: T]? {
        throw LocksProbeError.unexpectedRequest
    }
}
