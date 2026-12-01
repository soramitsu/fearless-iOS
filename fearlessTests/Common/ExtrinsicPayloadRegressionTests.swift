import Foundation
import SSFUtils
import XCTest
@testable import fearless

final class ExtrinsicPayloadRegressionTests: XCTestCase {
    func testLegacyPayloadBytesRemainStableForCapturedRuntimeMetadata() throws {
        let factories = try [
            RuntimeCodingServiceStub.createWestendCodingFactory(),
            RuntimeCodingServiceStub.createWestendCodingFactory(metadataVersion: 14),
            AssetHubRuntimeFixture(name: "polkadot").factory,
            AssetHubRuntimeFixture(name: "kusama").factory,
            AssetHubRuntimeFixture(name: "westend").factory
        ]

        for (index, factory) in factories.enumerated() {
            let metadata = factory.metadata
            XCTAssertEqual(metadata.metaReserved, 0x6174_656D)
            let module = try XCTUnwrap(metadata.getModuleIndex("System"), "Fixture \(index)")
            let callIndex = try XCTUnwrap(metadata.getCallIndex(in: "System", callName: "remark"), "Fixture \(index)")
            let function = try XCTUnwrap(metadata.getFunction(from: "System", with: "remark"))
            XCTAssertEqual(function.arguments.count, 1)
            let argument = try XCTUnwrap(function.arguments.first)
            let genesis = Data(repeating: 0x11, count: 32)
            let block = Data(repeating: 0x22, count: 32)
            let builder = try ExtrinsicBuilder(
                specVersion: factory.specVersion,
                transactionVersion: factory.txVersion,
                genesisHash: genesis.toHex()
            )
            .with(nonce: 34)
            .with(tip: 5)
            .with(era: .immortal, blockHash: block.toHex())
            .adding(call: RuntimeCall(moduleName: "System", callName: "remark", args: JSON.dictionaryValue([argument.name: .arrayValue([])])))

            // Empty remark vector, then legacy builder behavior: immortal era, compact nonce/tip, and
            // native fee asset None on Asset Hubs. Metadata-hash support belongs
            // to AssetHubExtrinsicBuilder and is deliberately unchanged here.
            var expected = Data([module, callIndex, 0, 0, 136, 20])
            if index >= 2 {
                expected.append(0)
            }
            for version in [factory.specVersion, factory.txVersion] {
                expected.append(contentsOf: (0 ..< 4).map { UInt8(truncatingIfNeeded: version >> ($0 * 8)) })
            }
            expected.append(genesis)
            expected.append(block)
            for _ in 0 ..< 3 {
                XCTAssertEqual(
                    try builder.buildSignature(encodingBy: factory.createEncoder(), metadata: metadata),
                    expected,
                    "Fixture \(index), metadata v\(metadata.version)"
                )
            }
        }
    }
}
