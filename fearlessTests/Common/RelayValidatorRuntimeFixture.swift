import RobinHood
import SSFRuntimeCodingService
import SSFUtils
import SSFModels
import XCTest
@testable import fearless

final class RelayValidatorRuntimeRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    let runtime: RelayValidatorRuntimeProvider
    init(failing: Bool = false) throws {
        runtime = try RelayValidatorRuntimeProvider(failing: failing)
    }

    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? {
        runtime
    }
}

final class RelayValidatorRuntimeProvider: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    let factory: RuntimeCoderFactoryProtocol
    let failing: Bool
    init(failing: Bool) throws {
        factory = try RuntimeCodingServiceStub.createWestendCodingFactory()
        self.failing = failing
    }

    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot {
        throw SSFRuntimeCodingService.RuntimeProviderError.providerUnavailable
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        ClosureOperation {
            if self.failing {
                throw SSFRuntimeCodingService.RuntimeProviderError.providerUnavailable
            }
            return self.factory
        }
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        if failing {
            throw SSFRuntimeCodingService.RuntimeProviderError.providerUnavailable
        }
        return factory
    }
}

extension RelayValidatorMergeFixture {
    func execute<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        let queue = OperationQueue()
        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        return try XCTUnwrap(wrapper.targetOperation.result).get()
    }
}
