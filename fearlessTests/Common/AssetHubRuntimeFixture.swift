import Foundation
import SSFModels
import SSFUtils
import SSFRuntimeCodingService
import RobinHood
import XCTest
@testable import fearless

final class AssetHubRuntimeFixture: RuntimeProviderProtocol, StakingRuntimeIdentifying {
    let chainId: String
    let factory: RuntimeCoderFactoryProtocol
    let snapshot: RuntimeSnapshot?
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion

    /// - Parameter minimumPeriod: replaces `Timestamp.MinimumPeriod`, which the Asset Hubs publish as zero.
    init(name: String, modifyingExtensions: (([RuntimeMetadataV14.ExtrinsicMetadata.SignedExtension]) -> [RuntimeMetadataV14.ExtrinsicMetadata.SignedExtension])? = nil, versioningData: Data? = nil, minimumPeriod: UInt64? = nil) throws {
        let index = ["polkadot": 0, "kusama": 1, "westend": 2][name]!
        chainId = AssetHubStakingRoute.routes[index].stakingChainId
        let spec: UInt32 = [2_005_001, 2_003_002, 1_025_002][index]
        let tx: UInt32 = [15, 15, 16][index]
        let original = try minimumPeriod.map { try Self.metadata(of: name, minimumPeriod: $0) }
            ?? RuntimeHelper.createRuntimeMetadata("asset-hub-\(name)-metadata-v14")
        let metadata: RuntimeMetadata
        if let modifyingExtensions = modifyingExtensions, let extrinsic = original.extrinsic as? RuntimeMetadataV14.ExtrinsicMetadata,
           let schema = original.schema, let type = extrinsic.type {
            metadata = try RuntimeMetadata.v14(types: schema.types, modules: original.modules.compactMap { $0 as? RuntimeMetadataV14.ModuleMetadata }, extrinsic: .init(type: type, version: extrinsic.version, signedExtensions: modifyingExtensions(extrinsic.signedExtensions)))
        } else { metadata = original }
        let definition = Data("{\"types\":{\"Index\":\"u32\",\"Balance\":\"u128\"}}".utf8)
        let catalog: TypeRegistryCatalog
        if let versioningData = versioningData {
            catalog = try TypeRegistryCatalog.createFromTypeDefinition(definition, versioningData: versioningData, runtimeMetadata: metadata, usedRuntimePaths: [:])
        } else {
            catalog = try TypeRegistryCatalog.createFromTypeDefinition(definition, runtimeMetadata: metadata, usedRuntimePaths: [:])
        }
        factory = TestRuntimeCoderFactory(catalog: catalog, specVersion: spec, txVersion: tx, metadata: metadata)
        snapshot = RuntimeSnapshot(typeRegistryCatalog: catalog, specVersion: spec, txVersion: tx, metadata: metadata)
    }

    private static func metadata(of name: String, minimumPeriod: UInt64) throws -> RuntimeMetadata {
        let url = try XCTUnwrap(Bundle(for: AssetHubRuntimeFixture.self).url(forResource: "asset-hub-\(name)-metadata-v14", withExtension: ""))
        // The constant's name, its type (u64) and the length of its value, as the metadata encodes them.
        let constant = (Data([13 << 2]) + Data("MinimumPeriod".utf8) + Data([12 << 2, 8 << 2])).toHex()
        let value = withUnsafeBytes(of: minimumPeriod.littleEndian) { Data($0) }.toHex()
        let hex = try String(contentsOf: url).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        XCTAssertEqual(hex.components(separatedBy: constant + String(repeating: "0", count: 16)).count, 2)
        let changed = hex.replacingOccurrences(of: constant + String(repeating: "0", count: 16), with: constant + value)
        return try RuntimeMetadata(scaleDecoder: ScaleDecoder(data: Data(hexStringSSF: changed)))
    }

    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot { snapshot! }
    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol { factory }
    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> { ClosureOperation { self.factory } }
}
