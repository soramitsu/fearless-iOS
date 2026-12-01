import BigInt
import Foundation
import IrohaCrypto
import SSFCrypto
import SSFExtrinsicKit
import SSFModels
import SSFSigner
import SSFUtils
import XCTest
@testable import fearless

enum SubstrateTransferFailure: Error, Equatable {
    case fee, submit, builder, unexpectedSigning
}

final class SubstrateTransferSignerProbe: NSObject, TransactionSignerProtocol {
    private(set) var calls = 0
    func sign(_: Data) throws -> IRSignatureProtocol {
        calls += 1
        throw SubstrateTransferFailure.unexpectedSigning
    }
}

final class SubstrateTransferBuilderProbe: ExtrinsicBuilderProtocol {
    var failure: Error?
    var transfers: [TransferCall] = []
    var xorless: [XorlessTransfer] = []
    var paths: [String] = []
    var tips: [BigUInt] = []

    func adding<T: RuntimeCallable>(call: T) throws -> Self {
        if let failure {
            throw failure
        }
        paths.append(call.moduleName + "." + call.callName)
        if let transfer = call.args as? TransferCall {
            transfers.append(transfer)
        }
        if let transfer = call.args as? XorlessTransfer {
            xorless.append(transfer)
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

    func with(tip: BigUInt) -> Self {
        tips.append(tip); return self
    }

    func with(appId _: BigUInt) -> Self {
        XCTFail("Retired appId must not be added"); return self
    }

    func with(shouldUseAtomicBatch _: Bool) -> Self {
        self
    }

    func adding(rawCall _: Data) throws -> Self {
        throw SubstrateTransferFailure.builder
    }

    func signing(by _: (Data) throws -> Data, of _: CryptoType, using _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Self {
        throw SubstrateTransferFailure.unexpectedSigning
    }

    func build(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw SubstrateTransferFailure.builder
    }

    func buildSignature(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw SubstrateTransferFailure.unexpectedSigning
    }
}

final class SubstrateTransferExtrinsicProbe: SSFExtrinsicKit.ExtrinsicServiceProtocol {
    let builder = SubstrateTransferBuilderProbe()
    var fee: SSFExtrinsicKit.FeeExtrinsicResult = .success(.init(inclusionFee: .init(baseFee: 11, lenFee: 23, adjustedWeightFee: 37)))
    var submitted: SSFExtrinsicKit.SubmitExtrinsicResult = .success("0xreviewed-transfer")
    var feeCalls = 0
    var submitCalls = 0
    var signers: [TransactionSignerProtocol] = []
    var callbackQueues: [String] = []

    func estimateFee(_ closure: @escaping SSFExtrinsicKit.ExtrinsicBuilderClosure, runningIn queue: DispatchQueue, completion: @escaping SSFExtrinsicKit.EstimateFeeClosure) {
        feeCalls += 1
        callbackQueues.append(queue.label)
        do { _ = try closure(builder); completion(fee) } catch { completion(.failure(error)) }
    }

    func submit(_ closure: @escaping SSFExtrinsicKit.ExtrinsicBuilderClosure, signer: TransactionSignerProtocol, runningIn queue: DispatchQueue, completion: @escaping SSFExtrinsicKit.ExtrinsicSubmitClosure) {
        submitCalls += 1
        signers.append(signer)
        callbackQueues.append(queue.label)
        do { _ = try closure(builder); completion(submitted) } catch { completion(.failure(error)) }
    }

    func estimateFee(_: @escaping SSFExtrinsicKit.ExtrinsicBuilderIndexedClosure, runningIn _: DispatchQueue, numberOfExtrinsics _: Int, completion: @escaping SSFExtrinsicKit.EstimateFeeIndexedClosure) {
        XCTFail("A token transfer must use one extrinsic"); completion([])
    }

    func submit(_: @escaping SSFExtrinsicKit.ExtrinsicBuilderIndexedClosure, signer _: TransactionSignerProtocol, runningIn _: DispatchQueue, numberOfExtrinsics _: Int, completion: @escaping SSFExtrinsicKit.ExtrinsicSubmitIndexedClosure) {
        XCTFail("A token transfer must use one extrinsic"); completion([])
    }

    func submitAndWatch(_: @escaping SSFExtrinsicKit.ExtrinsicBuilderClosure, signer _: TransactionSignerProtocol, runningIn _: DispatchQueue, completion: @escaping SSFExtrinsicKit.ExtrinsicSubmitAndWatchClosure) {
        XCTFail("Unexpected watch request"); completion(.failure(SubstrateTransferFailure.submit), nil)
    }
}

final class SubstrateTransferFeeListener: TransferFeeEstimationListener {
    var fees: [BigUInt] = []
    var errors: [Error] = []
    func didReceiveFee(fee: BigUInt) {
        fees.append(fee)
    }

    func didReceiveFeeError(feeError: Error) {
        errors.append(feeError)
    }
}

struct SubstrateTransferFixture {
    let extrinsic = SubstrateTransferExtrinsicProbe()
    let signer = SubstrateTransferSignerProbe()
    let account = Data(repeating: 0x37, count: 32)
    let asset = SendPresenterFixture.chainAsset(chainId: "transfer-contract-chain", symbol: "TOK", precision: 12)
    let amount = (BigUInt(1) << 128) - 1
    let service: SubstrateTransferService

    init() {
        service = SubstrateTransferService(extrinsicService: extrinsic, callFactory: SubstrateCallFactoryDefault(runtimeService: DummyRuntimeProvider()), signer: signer)
    }

    func transfer(receiver: String? = nil, tip: BigUInt? = nil) throws -> Transfer {
        try Transfer(chainAsset: asset, amount: amount, receiver: receiver ?? account.toAddress(using: .sfSubstrate(42)), tip: tip, appId: 17)
    }

    func xorlessTransfer() -> XorlessTransfer {
        XorlessTransfer(
            dexId: "0",
            assetId: SoraAssetId(wrappedValue: "0x" + String(repeating: "11", count: 32)),
            receiver: account,
            amount: amount,
            desiredXorAmount: 19,
            maxAmountIn: amount + 3,
            selectedSourceTypes: [["XYKPool", nil]],
            filterMode: PolkaswapCallFilterModeType(wrappedName: "AllowSelected", wrappedValue: nil),
            additionalData: Data([0, 255, 42])
        )
    }

    func assertTransfer(account expected: Data? = nil, tip: BigUInt? = nil, file: StaticString = #filePath, line: UInt = #line) throws {
        let call = try XCTUnwrap(extrinsic.builder.transfers.first, file: file, line: line)
        XCTAssertEqual(extrinsic.builder.transfers.count, 1, file: file, line: line)
        XCTAssertEqual(extrinsic.builder.paths, ["Balances.transfer"], file: file, line: line)
        XCTAssertEqual(call.value, amount, file: file, line: line)
        if case let .accoundId(destination) = call.dest {
            XCTAssertEqual(destination, expected ?? account, file: file, line: line)
        } else {
            XCTFail("Expected exact account-id destination", file: file, line: line)
        }
        XCTAssertEqual(extrinsic.builder.tips, tip.map { [$0] } ?? [], file: file, line: line)
        XCTAssertEqual(extrinsic.callbackQueues, [DispatchQueue.main.label], file: file, line: line)
    }

    func assertXorless(file: StaticString = #filePath, line: UInt = #line) throws {
        let call = try XCTUnwrap(extrinsic.builder.xorless.first, file: file, line: line)
        XCTAssertEqual(extrinsic.builder.xorless.count, 1, file: file, line: line)
        XCTAssertEqual(call.receiver, account, file: file, line: line)
        XCTAssertEqual(call.amount, amount, file: file, line: line)
        XCTAssertEqual(call.desiredXorAmount, 19, file: file, line: line)
        XCTAssertEqual(call.maxAmountIn, amount + 3, file: file, line: line)
        XCTAssertEqual(call.dexId, "0", file: file, line: line)
        XCTAssertEqual(call.assetId.value, "0x" + String(repeating: "11", count: 32), file: file, line: line)
        XCTAssertEqual(call.selectedSourceTypes, [["XYKPool", nil]], file: file, line: line)
        XCTAssertEqual(call.filterMode.name, "AllowSelected", file: file, line: line)
        XCTAssertEqual(call.additionalData, Data([0, 255, 42]), file: file, line: line)
        XCTAssertTrue(extrinsic.builder.tips.isEmpty, file: file, line: line)
    }
}
