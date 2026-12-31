@testable import fearless
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils

final class PoolOperationCoder: RuntimeCoderFactoryProtocol {
    let base: RuntimeCoderFactoryProtocol
    let metadata: RuntimeMetadata
    var specVersion: UInt32 { base.specVersion }
    var txVersion: UInt32 { base.txVersion }

    init() throws {
        base = try RuntimeCodingServiceStub.createWestendCodingFactory()
        let entries = ["BondedPools", "Metadata"].map {
            RuntimeMetadataV1.StorageEntryMetadata(
                name: $0, modifier: .optional,
                type: .map(MapEntry(hasher: .twox64Concat, key: "u32", value: "u32", unused: false)),
                defaultValue: Data(), documentation: []
            )
        }
        metadata = try RuntimeMetadata.v1(
            modules: [RuntimeMetadataV1.ModuleMetadata(
                name: "NominationPools", storage: .init(prefix: "NominationPools", entries: entries),
                calls: nil, events: nil, constants: [], errors: [], index: 1
            )],
            extrinsic: .init(version: 4, signedExtensions: [])
        )
    }

    func createEncoder() -> DynamicScaleEncoding { base.createEncoder() }
    func createDecoder(from data: Data) throws -> DynamicScaleDecoding { try base.createDecoder(from: data) }
}

final class PoolOperationRuntime: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    let factory: PoolOperationCoder
    var failure: Error?
    init() throws { factory = try PoolOperationCoder() }
    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot {
        throw SSFRuntimeCodingService.RuntimeProviderError.providerUnavailable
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

final class PoolOperationRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    var hasConnection = true
    var hasRuntime = true
    let runtime: PoolOperationRuntime
    let engine = PoolOperationEngine()
    init(runtime: PoolOperationRuntime) { self.runtime = runtime }
    override func getConnection(for _: ChainModel.Id) -> JSONRPCEngine? { hasConnection ? engine : nil }
    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? { hasRuntime ? runtime : nil }
}
