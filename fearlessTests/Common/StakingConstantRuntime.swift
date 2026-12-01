import RobinHood
import SSFRuntimeCodingService
import SSFUtils
@testable import fearless

/// A runtime whose metadata holds only the given `u32` constants.
final class StakingConstantRuntime: RuntimeCodingServiceProtocol {
    let snapshot: RuntimeSnapshot?
    let factory: RuntimeCoderFactoryProtocol
    var failure: Error?

    static let defaults: [fearless.ConstantCodingPath: UInt32] = [
        .lockUpPeriod: 28, .eraLength: 6, .sessionLength: 10, .babeBlockTime: 6000,
        .existentialDeposit: 5, .maxNominatorRewardedPerValidator: 2
    ]

    init(values: [fearless.ConstantCodingPath: UInt32] = StakingConstantRuntime.defaults) throws {
        let groups = Dictionary(grouping: values.keys, by: \.moduleName)
        let modules = try groups.keys.sorted().enumerated().map { index, module in
            let constants = try groups[module, default: []].map { path in
                RuntimeMetadataV1.ModuleConstantMetadata(
                    name: path.constantName, type: "u32",
                    value: try values[path, default: 0].scaleEncoded(), documentation: []
                )
            }
            return RuntimeMetadataV1.ModuleMetadata(
                name: module, storage: nil, calls: nil, events: nil,
                constants: constants, errors: [], index: UInt8(index)
            )
        }
        let metadata = try RuntimeMetadata.v1(
            modules: modules, extrinsic: .init(version: 4, signedExtensions: [])
        )
        let catalog = try TypeRegistryCatalog.createFromTypeDefinition(
            Data("{\"types\":{}}".utf8), runtimeMetadata: metadata, usedRuntimePaths: [:]
        )
        snapshot = RuntimeSnapshot(
            typeRegistryCatalog: catalog,
            specVersion: 1,
            txVersion: 1,
            metadata: metadata
        )
        factory = TestRuntimeCoderFactory(catalog: catalog, specVersion: 1, txVersion: 1, metadata: metadata)
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        ClosureOperation {
            if let failure = self.failure { throw failure }
            return self.factory
        }
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        if let failure { throw failure }
        return factory
    }
}
