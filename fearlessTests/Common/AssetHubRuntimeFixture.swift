import Foundation
import SSFModels
import SSFUtils
import SSFRuntimeCodingService
import RobinHood
@testable import fearless

final class AssetHubRuntimeFixture: RuntimeProviderProtocol, StakingRuntimeIdentifying {
    let chainId: String
    let factory: RuntimeCoderFactoryProtocol
    let snapshot: RuntimeSnapshot?
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion

    init(name: String) throws {
        let index = ["polkadot": 0, "kusama": 1, "westend": 2][name]!
        chainId = AssetHubStakingRoute.routes[index].stakingChainId
        let spec: UInt32 = [2_005_001, 2_003_002, 1_025_002][index]
        let tx: UInt32 = [15, 15, 16][index]
        let metadata = try RuntimeHelper.createRuntimeMetadata("asset-hub-\(name)-metadata-v14")
        let catalog = try TypeRegistryCatalog.createFromTypeDefinition(
            Data("{\"types\":{}}".utf8), runtimeMetadata: metadata, usedRuntimePaths: [:]
        )
        factory = TestRuntimeCoderFactory(catalog: catalog, specVersion: spec, txVersion: tx, metadata: metadata)
        snapshot = RuntimeSnapshot(typeRegistryCatalog: catalog, specVersion: spec, txVersion: tx, metadata: metadata)
    }

    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot { snapshot! }
    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol { factory }
    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> { ClosureOperation { self.factory } }
}
