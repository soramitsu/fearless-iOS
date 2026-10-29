import BigInt
import Foundation
import IrohaCrypto
import SSFUtils
@testable import fearless

enum BridgeContractFailure: Error, Equatable {
    case builder, runtime, balance
}

final class BridgeCallCapture: ExtrinsicBuilderProtocol {
    var failure: Error?
    private(set) var modules: [String] = []
    private(set) var calls: [String] = []
    private(set) var arguments: [Data] = []

    func adding<T: RuntimeCallable>(call: T) throws -> Self {
        if let failure = failure { throw failure }
        modules.append(call.moduleName)
        calls.append(call.callName)
        arguments.append(try JSONEncoder().encode(call.args))
        return self
    }

    func with<A: Codable>(address _: A) throws -> Self { self }
    func with(nonce _: UInt32) -> Self { self }
    func with(era _: Era, blockHash _: String) -> Self { self }
    func with(tip _: BigUInt) -> Self { self }
    func with(appId _: BigUInt) -> Self { self }
    func with(shouldUseAtomicBatch _: Bool) -> Self { self }
    func adding(rawCall _: Data) throws -> Self { throw BridgeContractFailure.builder }

    func signing(
        by _: (Data) throws -> Data, of _: CryptoType, using _: DynamicScaleEncoding, metadata _: RuntimeMetadata
    ) throws -> Self { throw BridgeContractFailure.builder }

    func build(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw BridgeContractFailure.builder
    }

    func buildSignature(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw BridgeContractFailure.builder
    }
}
