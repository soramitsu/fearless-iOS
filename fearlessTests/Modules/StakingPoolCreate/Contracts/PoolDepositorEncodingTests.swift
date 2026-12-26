import BigInt
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class PoolDepositorEncodingTests: XCTestCase {
    private struct Calls: Codable { let calls: [JSON] }

    func testAllRetainedAssetHubMetadataEncodeAnUnsignedAtomicCreateMetadataRoleTransfer() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let plan = try XCTUnwrap(fixture.data().callPlan)
        for name in ["westend", "polkadot", "kusama"] {
            let runtime = try AssetHubRuntimeFixture(name: name)
            let factory = SubstrateCallFactoryDefault(runtimeService: runtime)
            let create = try factory.createPool(
                amount: 1000, root: .accoundId(plan.depositor),
                nominator: .accoundId(plan.nominator), bouncer: .accoundId(plan.bouncer)
            )
            let metadata = factory.setPoolMetadata(poolId: "18", metadata: Data("Four roles".utf8))
            let transfer = factory.nominationPoolUpdateRoles(poolId: "18", roles: plan.roles)
            let calls = try [
                create.toScaleCompatibleJSON(),
                metadata.toScaleCompatibleJSON(),
                transfer.toScaleCompatibleJSON()
            ]
            let batch = RuntimeCall(moduleName: "Utility", callName: "batch_all", args: Calls(calls: calls))
            let callEncoder = runtime.factory.createEncoder()
            try callEncoder.append(json: batch.toScaleCompatibleJSON(), type: GenericType.call.name)
            let body = try Data([4]) + callEncoder.encode()
            let outer = runtime.factory.createEncoder()
            try outer.append(encodable: body)
            let expected = try outer.encode()

            let builder = try AssetHubExtrinsicBuilder(factory: runtime.factory, genesisHash: runtime.chainId)
                .with(shouldUseAtomicBatch: false)
            _ = try plan.builder(using: factory)(builder)
            let actual = try builder.build(
                encodingBy: runtime.factory.createEncoder(),
                metadata: runtime.factory.metadata
            )
            XCTAssertEqual(actual, expected, name)
            let decoder = try ScaleDecoder(data: actual)
            _ = try BigUInt(scaleDecoder: decoder)
            XCTAssertEqual(try UInt8(scaleDecoder: decoder), 4, "No signature or private key is used")
        }
    }
}
