import XCTest
import SSFUtils
import SSFModels
import BigInt
@testable import fearless

final class AssetHubBuilderBoundaryTests: XCTestCase {
    private struct Calls: Codable { let calls: [JSON] }

    func testLargeAtomicBatchHashesExactMetadataEncodedPayloadAndRawCallMatches() throws {
        let runtime = try AssetHubRuntimeFixture(name: "polkadot")
        let factory = SubstrateCallFactoryDefault(runtimeService: runtime)
        let builder = try AssetHubExtrinsicBuilder(factory: runtime.factory, genesisHash: runtime.chainId).with(nonce: 34)
        let calls = (0 ..< 100).map { _ in factory.unbond(amount: 12345) }
        for call in calls { _ = try builder.adding(call: call) }
        let jsonCalls = try calls.map { try $0.toScaleCompatibleJSON() }
        let batch = RuntimeCall(moduleName: "Utility", callName: "batch_all", args: Calls(calls: jsonCalls))
        let encoder = runtime.factory.createEncoder()
        try encoder.append(json: batch.toScaleCompatibleJSON(), type: GenericType.call.name)
        let encodedCall = try encoder.encode()
        let genesis = try Data(hexStringSSF: runtime.chainId)
        let extensions = try AssetHubSignedExtensions(factory: runtime.factory, genesis: genesis, block: genesis, era: .immortal, nonce: 34, tip: 0).encode()
        let payload = encodedCall + extensions.extra + extensions.additional
        XCTAssertGreaterThan(payload.count, 256)
        XCTAssertEqual(try builder.buildSignature(encodingBy: runtime.factory.createEncoder(), metadata: runtime.factory.metadata), try payload.blake2b32())
        let raw = try AssetHubExtrinsicBuilder(factory: runtime.factory, genesisHash: runtime.chainId).with(nonce: 34).adding(rawCall: encodedCall)
        XCTAssertEqual(try raw.buildSignature(encodingBy: runtime.factory.createEncoder(), metadata: runtime.factory.metadata), try payload.blake2b32())
        XCTAssertThrowsError(try raw.adding(rawCall: encodedCall + Data([0])))
        XCTAssertThrowsError(try raw.adding(rawCall: Data([255])))
        _ = builder.with(shouldUseAtomicBatch: false)
        XCTAssertNotEqual(try builder.buildSignature(encodingBy: runtime.factory.createEncoder(), metadata: runtime.factory.metadata), try payload.blake2b32())
    }

    func testDummyFeeSignaturesUseEachNativeCryptoVariantAndRejectMalformedLengths() throws {
        let runtime = try AssetHubRuntimeFixture(name: "westend")
        let factory = SubstrateCallFactoryDefault(runtimeService: runtime)
        for (type, count) in [(CryptoType.ed25519, 64), (.sr25519, 64), (.ecdsa, 65)] {
            let builder = try AssetHubExtrinsicBuilder(factory: runtime.factory, genesisHash: runtime.chainId)
                .with(address: MultiAddress.accoundId(Data(repeating: 1, count: 32))).with(nonce: 0).adding(call: factory.chill())
            _ = try builder.signing(by: { _ in Data(repeating: 0, count: count) }, of: type, using: runtime.factory.createEncoder(), metadata: runtime.factory.metadata)
            XCTAssertFalse(try builder.build(encodingBy: runtime.factory.createEncoder(), metadata: runtime.factory.metadata).isEmpty)
            XCTAssertThrowsError(try builder.signing(by: { _ in Data(repeating: 0, count: count - 1) }, of: type, using: runtime.factory.createEncoder(), metadata: runtime.factory.metadata))
        }
    }

    func testSignerCannotMutatePayloadBeforeSignatureIsAttached() throws {
        let runtime = try AssetHubRuntimeFixture(name: "kusama")
        let builder = try AssetHubExtrinsicBuilder(factory: runtime.factory, genesisHash: runtime.chainId)
            .with(address: MultiAddress.accoundId(Data(repeating: 1, count: 32))).with(nonce: 0)
            .adding(call: SubstrateCallFactoryDefault(runtimeService: runtime).chill())
        XCTAssertThrowsError(try builder.signing(by: { _ in
            _ = builder.with(tip: 123)
            return Data(repeating: 0, count: 64)
        }, of: .ed25519, using: runtime.factory.createEncoder(), metadata: runtime.factory.metadata)) { error in
            guard case AssetHubExtrinsicBuilderError.payloadChangedDuringSigning = error else { return XCTFail("Unexpected \(error)") }
        }
        let bytes = try builder.build(encodingBy: runtime.factory.createEncoder(), metadata: runtime.factory.metadata)
        let decoder = try ScaleDecoder(data: bytes)
        _ = try BigUInt(scaleDecoder: decoder)
        XCTAssertEqual(try UInt8(scaleDecoder: decoder), 4)
    }
}
