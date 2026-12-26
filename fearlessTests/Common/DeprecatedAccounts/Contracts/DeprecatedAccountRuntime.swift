import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
@testable import fearless

final class DeprecatedAccountRuntime: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    let factory: RuntimeCoderFactoryProtocol
    var failure: Error?

    init(factory: RuntimeCoderFactoryProtocol) { self.factory = factory }
    func setup() {}
    func setupHot() {}
    func cleanup() {}

    func readySnapshot() async throws -> RuntimeSnapshot {
        throw DeprecatedAccountFailure.runtime
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        ClosureOperation {
            if let failure = self.failure { throw failure }
            return self.factory
        }
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        if let failure = failure { throw failure }
        return factory
    }
}

final class DeprecatedAccountRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    let runtime: DeprecatedAccountRuntime
    var hasRuntime = true
    var hasConnection = true
    let connection = MockConnection()
    private let lock = NSLock()
    private var runtimeRequests: [String] = []
    var requestedRuntimeChains: [String] {
        lock.lock()
        defer { lock.unlock() }
        return runtimeRequests
    }

    init(factory: RuntimeCoderFactoryProtocol) {
        runtime = DeprecatedAccountRuntime(factory: factory)
    }

    override func getRuntimeProvider(for chainId: ChainModel.Id) -> RuntimeProviderProtocol? {
        lock.lock()
        runtimeRequests.append(chainId)
        lock.unlock()
        return hasRuntime ? runtime : nil
    }

    override func getConnection(for _: ChainModel.Id) -> ChainConnection? {
        hasConnection ? connection : nil
    }
}
