import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

final class HeldRewardRuntime: RuntimeProviderProtocol {
    final class Gate {
        private let semaphore = DispatchSemaphore(value: 0)
        let started = XCTestExpectation(description: "issuance coder request started")
        let error: Error?
        init(error: Error? = nil) { self.error = error }
        func release() { semaphore.signal() }
        func wait() throws {
            started.fulfill()
            guard semaphore.wait(timeout: .now() + 5) == .success else {
                throw NSError(domain: "held reward runtime deadline", code: 1)
            }
            if let error { throw error }
        }
    }

    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    private let underlying: RuntimeProviderProtocol
    private let lock = NSLock()
    private var requestIndex = 0
    let gates: [Gate]
    init(underlying: RuntimeProviderProtocol, gates: [Gate]) {
        self.underlying = underlying; self.gates = gates
    }

    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot { try await underlying.readySnapshot() }
    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        try await underlying.fetchCoderFactory()
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        lock.lock()
        let gate = requestIndex < gates.count ? gates[requestIndex] : nil
        requestIndex += 1
        lock.unlock()
        let factory = underlying.fetchCoderFactoryOperation()
        let result = ClosureOperation<RuntimeCoderFactoryProtocol> {
            try gate?.wait()
            return try XCTUnwrap(factory.result).get()
        }
        // The service enqueues this operation itself, so this fixture executes its synchronous coder source here.
        result.configurationBlock = { factory.start() }
        return result
    }
}
