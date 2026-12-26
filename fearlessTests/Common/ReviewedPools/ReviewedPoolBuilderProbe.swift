import BigInt
import Foundation
import IrohaCrypto
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class ReviewedPoolBuilderProbe: ExtrinsicBuilderProtocol {
    var paths: [String] = []
    var atomic: [Bool] = []
    var deposits: [ReviewedPoolDepositCall] = []
    var withdrawals: [ReviewedPoolWithdrawCall] = []
    var registrations: [ReviewedPoolRegisterCall] = []
    var initializations: [ReviewedPoolInitializeCall] = []
    func adding<T: RuntimeCallable>(call: T) throws -> Self {
        paths.append(call.moduleName + "." + call.callName)
        if let value = call.args as? ReviewedPoolDepositCall {
            deposits.append(value)
        }
        if let value = call.args as? ReviewedPoolWithdrawCall {
            withdrawals.append(value)
        }
        if let value = call.args as? ReviewedPoolRegisterCall {
            registrations.append(value)
        }
        if let value = call.args as? ReviewedPoolInitializeCall {
            initializations.append(value)
        }
        return self
    }

    func with<A: Codable>(address _: A) throws -> Self {
        self
    }

    func with(nonce _: UInt32) -> Self {
        self
    }

    func with(era _: Era, blockHash _: String) -> Self {
        self
    }

    func with(tip _: BigUInt) -> Self {
        self
    }

    func with(appId _: BigUInt) -> Self {
        XCTFail("Unexpected retired appId"); return self
    }

    func with(shouldUseAtomicBatch: Bool) -> Self {
        atomic.append(shouldUseAtomicBatch); return self
    }

    func adding(rawCall _: Data) throws -> Self {
        throw ReviewedPoolFixtureError.builder
    }

    func signing(by _: (Data) throws -> Data, of _: CryptoType, using _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Self {
        throw ReviewedPoolFixtureError.signing
    }

    func build(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw ReviewedPoolFixtureError.builder
    }

    func buildSignature(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw ReviewedPoolFixtureError.signing
    }
}
