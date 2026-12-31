@testable import fearless
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils

final class DemeterSnapshotCoder: RuntimeCoderFactoryProtocol {
    let base: RuntimeCoderFactoryProtocol
    let metadata: RuntimeMetadata
    var specVersion: UInt32 { base.specVersion }
    var txVersion: UInt32 { base.txVersion }

    init(
        module: String = "DemeterFarmingPlatform",
        storage: [String] = ["Pools", "TokenInfos", "UserInfos"],
        calls: [String] = ["deposit", "withdraw", "get_rewards"]
    ) throws {
        base = try RuntimeCodingServiceStub.createWestendCodingFactory()
        let entries = storage.map {
            RuntimeMetadataV1.StorageEntryMetadata(
                name: $0, modifier: .optional,
                type: .map(MapEntry(hasher: .identity, key: "u32", value: "u32", unused: false)),
                defaultValue: Data(), documentation: []
            )
        }
        metadata = try RuntimeMetadata.v1(
            modules: [RuntimeMetadataV1.ModuleMetadata(
                name: module, storage: .init(prefix: module, entries: entries),
                calls: calls.map { .init(name: $0, arguments: [], documentation: []) },
                events: nil, constants: [], errors: [], index: 1
            )],
            extrinsic: .init(version: 4, signedExtensions: [])
        )
    }

    func createEncoder() -> DynamicScaleEncoding { base.createEncoder() }
    func createDecoder(from data: Data) throws -> DynamicScaleDecoding { try base.createDecoder(from: data) }
}

final class DemeterSnapshotRuntime: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    let factory: DemeterSnapshotCoder
    var failure: Error?
    init(factory: DemeterSnapshotCoder) { self.factory = factory }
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

final class DemeterSnapshotRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    let runtime: DemeterSnapshotRuntime
    let engine = PoolOperationEngine()
    var hasRuntime = true
    var hasConnection = true
    init(runtime: DemeterSnapshotRuntime) { self.runtime = runtime }
    override func getConnection(for _: ChainModel.Id) -> JSONRPCEngine? { hasConnection ? engine : nil }
    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? { hasRuntime ?
        runtime :
        nil
    }
}
