@testable import fearless
import RobinHood
import XCTest
import SSFRuntimeCodingService
import SSFUtils

final class ControlledPortionStorage: StorageRequestFactoryProtocol {
    final class Request {
        let rewards: [String?]
        let failure: Error?
        let held: Bool
        let started = XCTestExpectation(description: "scripted reward storage started")
        let completed = XCTestExpectation(description: "scripted reward completion delivered")
        private let gate = DispatchSemaphore(value: 0)
        var operation: Operation?
        init(_ rewards: [String?], held: Bool = false, failure: Error? = nil) {
            self.rewards = rewards; self.held = held; self.failure = failure
        }

        func release() { gate.signal() }
        func waitIfHeld() throws {
            guard held else { return }
            guard gate.wait(timeout: .now() + 5) == .success else {
                throw NSError(domain: "unreleased reward fixture gate", code: 1)
            }
        }

        func observeCompletion() {
            let original = operation?.completionBlock
            operation?.completionBlock = { [completed] in original?(); completed.fulfill() }
        }
    }

    private let lock = NSLock()
    private var nextRequest = 0
    let requests: [Request]
    init(_ requests: [Request]) { self.requests = requests }
    private func query<T: Decodable>(
        path _: fearless.StorageCodingPath,
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        prepare: @escaping () throws -> Void
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> {
        lock.lock()
        guard nextRequest < requests.count else {
            lock.unlock()
            return .createWithError(NSError(domain: "unexpected reward storage request", code: 1))
        }
        let request = requests[nextRequest]; nextRequest += 1; lock.unlock()
        let operation = ClosureOperation<[StorageResponse<T>]> {
            _ = try factory(); try prepare()
            request.started.fulfill()
            try request.waitIfHeld()
            if let failure = request.failure { throw failure }
            return try request.rewards.enumerated().map { index, reward in
                let json = try reward.map {
                    try JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed)
                }
                return try StorageResponse(
                    key: Data([UInt8(index)]),
                    data: json,
                    value: json.map { try JSONDecoder().decode(T.self, from: $0) }
                )
            }
        }
        request.operation = operation
        return CompoundOperationWrapper(targetOperation: operation)
    }

    func queryItems<K: Encodable, T: Decodable>(
        engine _: JSONRPCEngine, keyParams _: @escaping () throws -> [K],
        factory _: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath _: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> { .createWithError(unsupported()) }
    func queryItems<T: Decodable>(
        engine _: JSONRPCEngine, keys _: @escaping () throws -> [Data],
        factory _: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath _: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> { .createWithError(unsupported()) }
    func queryItems<T: Decodable>(
        engine _: JSONRPCEngine, keyParams _: @escaping () throws -> [[NMapKeyParamProtocol]],
        factory _: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath _: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> { .createWithError(unsupported()) }

    // Required by StorageRequestFactoryProtocol.
    // swiftlint:disable:next function_parameter_count
    func queryItems<K1: Encodable, K2: Encodable, T: Decodable>(
        engine _: JSONRPCEngine, keyParams1 _: @escaping () throws -> [K1],
        keyParams2 _: @escaping () throws -> [K2],
        factory _: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath _: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> { .createWithError(unsupported()) }

    // Required by StorageRequestFactoryProtocol.
    // swiftlint:disable:next function_parameter_count
    func queryChildItem<T: Decodable>(
        engine _: JSONRPCEngine, storageKeyParam _: @escaping () throws -> Data,
        childKeyParam _: @escaping () throws -> Data,
        factory _: @escaping () throws -> RuntimeCoderFactoryProtocol,
        mapper _: DynamicScaleDecodable, at _: Data?
    ) -> CompoundOperationWrapper<ChildStorageResponse<T>> { .createWithError(unsupported()) }

    func queryItemsByPrefix<T: Decodable>(
        engine _: JSONRPCEngine, keys: @escaping () throws -> [Data],
        factory: @escaping () throws -> RuntimeCoderFactoryProtocol,
        storagePath: fearless.StorageCodingPath, at _: Data?
    ) -> CompoundOperationWrapper<[StorageResponse<T>]> {
        query(path: storagePath, factory: factory) { _ = try keys() }
    }

    private func unsupported() -> NSError { NSError(domain: "unexpected storage request", code: 1) }
}
