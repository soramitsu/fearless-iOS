import Foundation
import SSFModels
import SSFStorageQueryKit
import SSFUtils

final class RewardPrefixPerformer: SSFStorageQueryKit.StorageRequestPerformer {
    struct Call { let item: String; let chainId: String }
    private let lock = NSLock()
    private var calls: [Call] = []
    var responses: [String: Data] = [:]
    var failures: [String: Error] = [:]
    var gate: RewardPrefixGate?
    private var waits: [(Int, () -> Void)] = []
    func whenCallsReach(_ count: Int, completion: @escaping () -> Void) {
        lock.lock()
        if calls.count >= count {
            lock.unlock(); completion()
        } else {
            waits.append((count, completion)); lock.unlock()
        }
    }

    var received: [Call] { lock.lock(); defer { lock.unlock() }; return calls }

    func set(_ name: String, value: [String: Any]) throws {
        responses[name] = try JSONSerialization.data(withJSONObject: value)
    }

    private func record(_ item: String, chainId: String) -> (Result<Data?, Error>, RewardPrefixGate?) {
        lock.lock()
        calls.append(Call(item: item, chainId: chainId))
        let result: Result<Data?, Error> = failures[item].map { .failure($0) } ?? .success(responses[item])
        let gate = gate
        let completed = waits.filter { $0.0 <= calls.count }
        waits.removeAll { $0.0 <= calls.count }
        lock.unlock()
        completed.forEach { $0.1() }
        return (result, gate)
    }

    func performPrefix<K: Decodable & Hashable, T: Decodable>(
        _ request: SSFStorageQueryKit.PrefixRequest, chain: ChainModel
    ) async throws -> [K: T]? {
        let response = record(request.storagePath.itemName, chainId: chain.chainId)
        await response.1?.wait()
        return try response.0.get().map { try JSONDecoder().decode([K: T].self, from: $0) }
    }

    func performSingle<T: Decodable>(
        _: SSFStorageQueryKit.StorageRequest, chain _: ChainModel
    ) async throws -> T? { throw unsupported() }
    func performSingle<T: Decodable>(
        _: SSFStorageQueryKit.StorageRequest,
        withCacheOptions _: CachedStorageRequestTrigger, chain _: ChainModel
    ) async -> AsyncThrowingStream<CachedStorageResponse<T>, Error> {
        AsyncThrowingStream { $0.finish(throwing: unsupported()) }
    }

    func performMultiple<K: Decodable & Hashable, T: Decodable>(
        _: MultipleRequest, chain _: ChainModel
    ) async throws -> [K: T]? { throw unsupported() }
    func performMultiple<K: Decodable & ScaleCodable & Hashable, T: Decodable>(
        _: MultipleRequest, withCacheOptions _: CachedStorageRequestTrigger, chain _: ChainModel
    ) async -> AsyncThrowingStream<CachedStorageResponse<[K: T]>, Error> {
        AsyncThrowingStream { $0.finish(throwing: unsupported()) }
    }

    func performPrefix<K: Decodable & ScaleCodable & Hashable, T: Decodable>(
        _: SSFStorageQueryKit.PrefixRequest,
        withCacheOptions _: CachedStorageRequestTrigger, chain _: ChainModel
    ) async -> AsyncThrowingStream<CachedStorageResponse<[K: T]>, Error> {
        AsyncThrowingStream { $0.finish(throwing: unsupported()) }
    }

    func perform(_: [any MixStorageRequest], chain _: ChainModel) async throws -> [MixStorageResponse] {
        throw unsupported()
    }

    private func unsupported() -> NSError { NSError(domain: "unexpected prefix fixture request", code: 1) }
}
