import BigInt
import Foundation
import XCTest
@testable import fearless

final class SubstrateTransferServiceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        SubstratePendingSendTestJournal.reset()
    }

    override func tearDown() {
        SubstratePendingSendTestJournal.reset()
        super.tearDown()
    }

    func testAsyncFeePreservesRecipientFullPrecisionAmountAndTip() async throws {
        let f = SubstrateTransferFixture()
        let fee = try await f.service.estimateFee(for: f.transfer(tip: 101))
        XCTAssertEqual(fee, 71)
        try f.assertTransfer(tip: 101)
        XCTAssertEqual(f.extrinsic.submitCalls, 0)
        XCTAssertEqual(f.signer.calls, 0)
    }

    func testAsyncFeeWithoutTipDoesNotAddAnImplicitTip() async throws {
        let f = SubstrateTransferFixture()
        _ = try await f.service.estimateFee(for: f.transfer())
        try f.assertTransfer()
    }

    func testIncompleteRecipientCanBeEstimatedWithoutSubmitting() async throws {
        let f = SubstrateTransferFixture()
        let fee = try await f.service.estimateFee(for: f.transfer(receiver: "not-yet-a-valid-address"))
        XCTAssertEqual(fee, 71)
        try f.assertTransfer(account: Data(count: 32))
        XCTAssertEqual(f.extrinsic.submitCalls, 0)
    }

    func testAsyncFeePropagatesRemoteFailure() async throws {
        let f = SubstrateTransferFixture()
        f.extrinsic.fee = .failure(SubstrateTransferFailure.fee)
        do { _ = try await f.service.estimateFee(for: f.transfer()); XCTFail("Fee failure must propagate") }
        catch { XCTAssertEqual(error as? SubstrateTransferFailure, .fee) }
    }

    func testAsyncFeePropagatesCallBuilderFailure() async throws {
        let f = SubstrateTransferFixture()
        f.extrinsic.builder.failure = SubstrateTransferFailure.builder
        do { _ = try await f.service.estimateFee(for: f.transfer()); XCTFail("Builder failure must propagate") }
        catch { XCTAssertEqual(error as? SubstrateTransferFailure, .builder) }
    }

    func testFeeListenerReceivesOneFeeAndExactTransferWithTip() throws {
        let f = SubstrateTransferFixture()
        let listener = SubstrateTransferFeeListener()
        try f.service.subscribeForFee(transfer: f.transfer(tip: 13), listener: listener)
        XCTAssertEqual(listener.fees, [71])
        XCTAssertTrue(listener.errors.isEmpty)
        try f.assertTransfer(tip: 13)
        XCTAssertEqual(f.extrinsic.submitCalls, 0)
    }

    func testFeeListenerSupportsIncompleteRecipientAndNoTip() throws {
        let f = SubstrateTransferFixture()
        let listener = SubstrateTransferFeeListener()
        try f.service.subscribeForFee(transfer: f.transfer(receiver: ""), listener: listener)
        XCTAssertEqual(listener.fees, [71])
        try f.assertTransfer(account: Data(count: 32))
    }

    func testFeeListenerReceivesRemoteErrorWithoutSuccess() throws {
        let f = SubstrateTransferFixture()
        let listener = SubstrateTransferFeeListener()
        f.extrinsic.fee = .failure(SubstrateTransferFailure.fee)
        try f.service.subscribeForFee(transfer: f.transfer(), listener: listener)
        XCTAssertTrue(listener.fees.isEmpty)
        XCTAssertEqual(listener.errors.count, 1)
        XCTAssertEqual(listener.errors.first as? SubstrateTransferFailure, .fee)
    }

    func testFeeListenerReceivesBuilderFailureWithoutSuccess() throws {
        let f = SubstrateTransferFixture()
        let listener = SubstrateTransferFeeListener()
        f.extrinsic.builder.failure = SubstrateTransferFailure.builder
        try f.service.subscribeForFee(transfer: f.transfer(), listener: listener)
        XCTAssertTrue(listener.fees.isEmpty)
        XCTAssertEqual(listener.errors.first as? SubstrateTransferFailure, .builder)
    }

    func testSubmitPreservesRecipientAmountTipAndSignerIdentity() async throws {
        let f = SubstrateTransferFixture()
        let hash = try await f.service.submit(transfer: f.transfer(tip: 29))
        XCTAssertEqual(hash, "0xreviewed-transfer")
        try f.assertTransfer(tip: 29)
        XCTAssertEqual(f.extrinsic.signers.count, 1)
        XCTAssertTrue(try (XCTUnwrap(f.extrinsic.signers.first) as AnyObject) === f.signer)
        XCTAssertEqual(f.extrinsic.feeCalls, 0)
    }

    func testSubmitWithoutTipDoesNotAddAnImplicitTip() async throws {
        let f = SubstrateTransferFixture()
        _ = try await f.service.submit(transfer: f.transfer())
        try f.assertTransfer()
    }

    func testInvalidSubmissionRecipientNeverReachesExtrinsicService() async throws {
        let f = SubstrateTransferFixture()
        do { _ = try await f.service.submit(transfer: f.transfer(receiver: "invalid")); XCTFail("Submission must reject invalid recipient") }
        catch { XCTAssertFalse(error is SubstrateTransferFailure) }
        XCTAssertEqual(f.extrinsic.submitCalls, 0)
        XCTAssertTrue(f.extrinsic.builder.paths.isEmpty)
        XCTAssertEqual(f.signer.calls, 0)
    }

    func testSubmissionFailureAfterTheExtrinsicLeftIsReportedInDoubtWithItsHash() async throws {
        let f = SubstrateTransferFixture()
        f.extrinsic.submitted = .failure(SubstrateTransferFailure.submit)
        do { _ = try await f.service.submit(transfer: f.transfer()); XCTFail("Submission failure must propagate") }
        catch { XCTAssertEqual(error as? PendingSendError, .outcomeUnknown(hash: f.extrinsic.draft.extrinsicHash)) }
    }

    func testSubmitPropagatesBuilderFailure() async throws {
        let f = SubstrateTransferFixture()
        f.extrinsic.builder.failure = SubstrateTransferFailure.builder
        do { _ = try await f.service.submit(transfer: f.transfer()); XCTFail("Builder failure must propagate") }
        catch { XCTAssertEqual(error as? SubstrateTransferFailure, .builder) }
    }

    func testXorlessFeePreservesPaymentLimitRouteAndAdditionalData() async throws {
        let f = SubstrateTransferFixture()
        let fee = try await f.service.estimateFee(for: f.xorlessTransfer())
        XCTAssertEqual(fee, 71)
        try f.assertXorless()
        XCTAssertEqual(f.extrinsic.submitCalls, 0)
        XCTAssertEqual(f.signer.calls, 0)
    }

    func testXorlessFeePropagatesRemoteFailure() async throws {
        let f = SubstrateTransferFixture()
        f.extrinsic.fee = .failure(SubstrateTransferFailure.fee)
        do { _ = try await f.service.estimateFee(for: f.xorlessTransfer()); XCTFail("Fee failure must propagate") }
        catch { XCTAssertEqual(error as? SubstrateTransferFailure, .fee) }
    }

    func testXorlessSubmitPreservesPaymentLimitRouteAndSigner() async throws {
        let f = SubstrateTransferFixture()
        let hash = try await f.service.submit(transfer: f.xorlessTransfer())
        XCTAssertEqual(hash, "0xreviewed-transfer")
        try f.assertXorless()
        XCTAssertTrue(try (XCTUnwrap(f.extrinsic.signers.first) as AnyObject) === f.signer)
    }

    func testXorlessSubmissionFailureAfterTheExtrinsicLeftIsReportedInDoubtWithItsHash() async throws {
        let f = SubstrateTransferFixture()
        f.extrinsic.submitted = .failure(SubstrateTransferFailure.submit)
        do { _ = try await f.service.submit(transfer: f.xorlessTransfer()); XCTFail("Submission failure must propagate") }
        catch { XCTAssertEqual(error as? PendingSendError, .outcomeUnknown(hash: f.extrinsic.draft.extrinsicHash)) }
    }

    func testXorlessFeeAndSubmissionPropagateBuilderFailure() async throws {
        let f = SubstrateTransferFixture()
        f.extrinsic.builder.failure = SubstrateTransferFailure.builder
        do { _ = try await f.service.estimateFee(for: f.xorlessTransfer()); XCTFail("Builder failure must propagate") }
        catch { XCTAssertEqual(error as? SubstrateTransferFailure, .builder) }
        do { _ = try await f.service.submit(transfer: f.xorlessTransfer()); XCTFail("Builder failure must propagate") }
        catch { XCTAssertEqual(error as? SubstrateTransferFailure, .builder) }
    }
}
