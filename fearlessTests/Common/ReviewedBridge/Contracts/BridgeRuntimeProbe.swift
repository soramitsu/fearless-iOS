import Foundation
import RobinHood
import SSFRuntimeCodingService
import SSFUtils
@testable import fearless

final class BridgeRuntimeProbe: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    let factory: RuntimeCoderFactoryProtocol
    var failure: Error?
    private(set) var fetches = 0

    init(modules: [RuntimeMetadataV1.ModuleMetadata], spec: UInt32 = 7) throws {
        let metadata = try RuntimeMetadata.v1(modules: modules, extrinsic: .init(version: 4, signedExtensions: []))
        let catalog = try TypeRegistryCatalog.createFromTypeDefinition(
            Data("{\"types\":{\"Balance\":\"u128\"}}".utf8),
            runtimeMetadata: metadata, usedRuntimePaths: [:]
        )
        factory = TestRuntimeCoderFactory(catalog: catalog, specVersion: spec, txVersion: 1, metadata: metadata)
        snapshot = RuntimeSnapshot(typeRegistryCatalog: catalog, specVersion: spec, txVersion: 1, metadata: metadata)
    }

    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot {
        guard let snapshot = snapshot else { throw BridgeContractFailure.runtime }
        return snapshot
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        ClosureOperation { self.factory }
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        fetches += 1
        if let failure = failure { throw failure }
        return factory
    }

    static func call(
        _ name: String = "burn",
        arguments: [String] = ["network_id", "asset_id", "recipient", "amount"]
    ) -> RuntimeMetadataV1.FunctionMetadata {
        .init(name: name, arguments: arguments.map { .init(name: $0, type: "Balance") }, documentation: [])
    }

    static func module(
        _ name: String = "bridge_proxy",
        calls: [RuntimeMetadataV1.FunctionMetadata]? = [BridgeRuntimeProbe.call()], index: UInt8 = 1
    ) -> RuntimeMetadataV1.ModuleMetadata {
        .init(name: name, storage: nil, calls: calls, events: nil, constants: [], errors: [], index: index)
    }
}
