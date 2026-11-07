import BigInt
@testable import fearless
import Foundation
import IrohaCrypto
import SSFModels
import SSFUtils
import XCTest

final class PolkamarktContractFailure: Error {}

final class PolkamarktContractBuilder: ExtrinsicBuilderProtocol {
    var paths: [String] = []
    var encoded: [Data] = []
    var failure: Error?

    func adding(call: some RuntimeCallable) throws -> Self {
        if let failure {
            throw failure
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoded.append(encoder.encode(call))
        paths.append(call.moduleName + "." + call.callName)
        return self
    }

    func with(address _: some Codable) throws -> Self {
        XCTFail("Unexpected address mutation"); return self
    }

    func with(nonce _: UInt32) -> Self {
        XCTFail("Unexpected nonce mutation"); return self
    }

    func with(era _: Era, blockHash _: String) -> Self {
        XCTFail("Unexpected era mutation"); return self
    }

    func with(tip _: BigUInt) -> Self {
        XCTFail("Unexpected tip mutation"); return self
    }

    func with(appId _: BigUInt) -> Self {
        XCTFail("Unexpected retired appId"); return self
    }

    func with(shouldUseAtomicBatch _: Bool) -> Self {
        XCTFail("Unexpected batch mutation"); return self
    }

    func adding(rawCall _: Data) throws -> Self {
        XCTFail("Expected typed runtime call"); throw PolkamarktContractFailure()
    }

    func signing(by _: (Data) throws -> Data, of _: CryptoType, using _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Self {
        XCTFail("No signing is permitted"); throw PolkamarktContractFailure()
    }

    func build(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        XCTFail("No extrinsic building is permitted"); throw PolkamarktContractFailure()
    }

    func buildSignature(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        XCTFail("No signatures are permitted"); throw PolkamarktContractFailure()
    }
}
