import BigInt
import XCTest
@testable import fearless

@MainActor
final class SendConfirmRuntimeSubmitTests: XCTestCase {
    func testTransferSubmissionPreservesAmountRecipientTipAppAndHash() async throws {
        let f = SendConfirmRuntimeFixture(); f.interactor.submitExtrinsic()
        await f.wait { f.output.transfers.count == 1 }
        let transfer = try XCTUnwrap(f.service.submitted.first)
        XCTAssertEqual(transfer.chainAsset.identifier, f.asset.identifier)
        XCTAssertEqual(transfer.amount, 125); XCTAssertEqual(transfer.receiver, "recipient")
        XCTAssertEqual(transfer.tip, 9); XCTAssertEqual(transfer.appId, 4)
        XCTAssertEqual(try f.output.transfers[0].get(), "submitted-hash")
        XCTAssertTrue(f.service.xorless.isEmpty); XCTAssertEqual(f.output.deliveryThreads, [true])
    }

    func testXorlessSubmissionUsesItsOwnCallAndReturnsHash() async throws {
        let f = SendConfirmRuntimeFixture(xorless: true); f.interactor.submitExtrinsic()
        await f.wait { f.output.transfers.count == 1 }
        let transfer = try XCTUnwrap(f.service.xorless.first)
        XCTAssertEqual(transfer.amount, 125); XCTAssertEqual(transfer.receiver, Data(repeating: 3, count: 32))
        XCTAssertEqual(transfer.desiredXorAmount, 2); XCTAssertEqual(transfer.maxAmountIn, 140)
        XCTAssertEqual(try f.output.transfers[0].get(), "submitted-hash"); XCTAssertTrue(f.service.submitted.isEmpty)
    }

    func testSubmissionFailureReachesPresenterWithoutSuccessHash() async throws {
        let f = SendConfirmRuntimeFixture(); let error = NSError(domain: "submit", code: 81)
        f.service.submitResult = .failure(error); f.interactor.submitExtrinsic()
        await f.wait { f.output.transfers.count == 1 }
        XCTAssertThrowsError(try f.output.transfers[0].get()) { XCTAssertEqual($0 as NSError, error) }
        XCTAssertEqual(f.output.deliveryThreads, [true])
    }

    func testSubmissionDependencyFailureNeverInvokesTransferService() async throws {
        let f = SendConfirmRuntimeFixture(); let error = NSError(domain: "submit-dependencies", code: 82)
        f.provider.error = error; f.interactor.submitExtrinsic()
        await f.wait { f.output.transfers.count == 1 }
        XCTAssertTrue(f.service.submitted.isEmpty)
        XCTAssertThrowsError(try f.output.transfers[0].get()) { XCTAssertEqual($0 as NSError, error) }
    }

    func testAcknowledgementUsesExactHashAndOriginalTransfer() async throws {
        let f = SendConfirmRuntimeFixture(); let accepted = await f.acknowledge("exact-hash")
        XCTAssertTrue(accepted)
        let value = try XCTUnwrap(f.service.acknowledgements.first)
        XCTAssertEqual(value.0, "exact-hash"); XCTAssertEqual(value.1.receiver, "recipient")
        XCTAssertEqual(value.1.amount, 125); XCTAssertEqual(value.1.tip, 9)
        XCTAssertTrue(f.service.recovered.isEmpty)
    }

    func testRejectedAcknowledgementDoesNotBecomeSuccess() async {
        let f = SendConfirmRuntimeFixture(); f.service.acknowledgementResult = false
        let accepted = await f.acknowledge(); XCTAssertFalse(accepted)
    }

    func testAcknowledgementDependencyFailureReturnsFalse() async {
        let f = SendConfirmRuntimeFixture(); f.provider.error = NSError(domain: "ack-dependencies", code: 83)
        let accepted = await f.acknowledge(); XCTAssertFalse(accepted)
        XCTAssertTrue(f.service.acknowledgements.isEmpty)
    }

    func testXorlessCallCannotAcknowledgeAStandardTransfer() async {
        let f = SendConfirmRuntimeFixture(xorless: true)
        let accepted = await f.acknowledge(); XCTAssertFalse(accepted)
        XCTAssertTrue(f.provider.requested.isEmpty); XCTAssertTrue(f.service.acknowledgements.isEmpty)
    }

    func testRecoveredAcknowledgementUsesTheRecoveredIdentityInsteadOfCurrentForm() async throws {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton())
        let identity = try TonTransferIntentIdentity(request: TonNativeEstimateRequest(
            publicKey: Data(repeating: 1, count: 32),
            senderAddress: "0:" + String(repeating: "11", count: 32),
            recipientAddress: "0:" + String(repeating: "22", count: 32),
            amountNanotons: "987", bounce: true, comment: "previous transfer"
        ))
        let accepted = await f.acknowledge("recovered-hash", identity: identity)
        XCTAssertTrue(accepted); XCTAssertTrue(f.service.acknowledgements.isEmpty)
        let recorded = try XCTUnwrap(f.service.recovered.first)
        XCTAssertEqual(recorded.0, "recovered-hash"); XCTAssertEqual(recorded.1, identity)
    }
}
