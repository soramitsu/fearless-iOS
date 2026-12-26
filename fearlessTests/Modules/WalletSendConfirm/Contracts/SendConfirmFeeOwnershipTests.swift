import BigInt
import XCTest
@testable import fearless

@MainActor
final class SendConfirmFeeOwnershipTests: XCTestCase {
    func testNonTonFeePresentationNeedsNoTonAcknowledgement() async {
        let f = SendConfirmRuntimeFixture(); let accepted = await f.confirm(700)
        XCTAssertTrue(accepted); XCTAssertTrue(f.provider.requested.isEmpty)
    }

    func testTonPresentationWithoutDisplayedQuoteIsRejected() async {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton())
        let accepted = await f.confirm(); XCTAssertFalse(accepted)
        XCTAssertTrue(f.service.confirmations.isEmpty)
    }

    func testTonPresentationRejectsDifferentRawFeeWithoutCallingService() async {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton()); await f.quote()
        let accepted = await f.confirm(34); XCTAssertFalse(accepted)
        XCTAssertTrue(f.service.confirmations.isEmpty)
    }

    func testTonPresentationPassesExactOpaqueIdAndRawFeeToService() async throws {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton())
        let fee = BigUInt(1) << 120
        await f.quote(fee, id: "opaque:α:0007")
        let accepted = await f.confirm(fee); XCTAssertTrue(accepted)
        let confirmation = try XCTUnwrap(f.service.confirmations.first)
        XCTAssertEqual(confirmation.0, "opaque:α:0007"); XCTAssertEqual(confirmation.1, fee)
        XCTAssertEqual(try f.output.fees.last?.get().fee, fee.description)
    }

    func testEqualAmountNewQuoteRetainsLatestIdentity() async throws {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton())
        await f.quote(id: "first"); await f.quote(id: "second")
        let accepted = await f.confirm(); XCTAssertTrue(accepted)
        XCTAssertEqual(f.service.confirmations.map(\.0), ["second"])
        XCTAssertEqual(try f.output.fees.map { try $0.get().fee }, ["33", "33"])
    }

    func testServiceCanRejectDisplayedTonQuote() async {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton()); await f.quote()
        f.service.confirmationResult = false
        let accepted = await f.confirm(); XCTAssertFalse(accepted)
    }

    func testTonConfirmationDependencyFailureReturnsFalse() async {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton()); await f.quote()
        f.provider.error = NSError(domain: "confirm-dependencies", code: 91)
        let accepted = await f.confirm(); XCTAssertFalse(accepted)
        XCTAssertTrue(f.service.confirmations.isEmpty)
    }

    func testOrdinaryFeeClearsOpaqueTonPresentation() async throws {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton()); await f.quote()
        f.interactor.didReceiveFee(fee: 33); await f.settle()
        let accepted = await f.confirm(); XCTAssertFalse(accepted)
        XCTAssertEqual(try f.output.fees.last?.get().fee, "33")
    }

    func testFeeErrorInvalidatesPreviouslyDisplayedTonQuote() async throws {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton()); await f.quote()
        let error = NSError(domain: "fee-estimate", code: 92)
        f.interactor.didReceiveFeeError(feeError: error); await f.settle()
        let accepted = await f.confirm(); XCTAssertFalse(accepted)
        XCTAssertThrowsError(try XCTUnwrap(f.output.fees.last).get()) { XCTAssertEqual($0 as NSError, error) }
        XCTAssertTrue(f.service.confirmations.isEmpty)
    }

    func testRefreshInvalidatesDisplayedTonQuoteBeforeNewSubscriptionArrives() async {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton()); await f.quote()
        await f.subscribe()
        let accepted = await f.confirm(); XCTAssertFalse(accepted)
        XCTAssertTrue(f.service.confirmations.isEmpty)
    }

    func testFeeCallbackFromCurrentSubscriptionPublishesOnMain() async throws {
        let f = SendConfirmRuntimeFixture(); await f.subscribe()
        let listener = try XCTUnwrap(f.service.listeners.first)
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { listener.didReceiveFee(fee: 45); continuation.resume() }
        }
        await f.settle()
        XCTAssertEqual(try f.output.fees.last?.get().fee, "45")
        XCTAssertEqual(f.output.deliveryThreads, [true])
    }

    func testOlderFeeSubscriptionCannotReplaceRefreshedFee() async throws {
        let f = SendConfirmRuntimeFixture(); await f.subscribe(); await f.subscribe()
        f.service.listeners[1].didReceiveFee(fee: 20)
        f.service.listeners[0].didReceiveFee(fee: 90); await f.settle()
        XCTAssertEqual(try f.output.fees.map { try $0.get().fee }, ["20"])
    }

    func testOlderFeeFailureCannotReplaceRefreshedFee() async throws {
        let f = SendConfirmRuntimeFixture(); await f.subscribe(); await f.subscribe()
        f.service.listeners[1].didReceiveFee(fee: 20)
        f.service.listeners[0].didReceiveFeeError(feeError: NSError(domain: "old-fee", code: 93)); await f.settle()
        XCTAssertEqual(f.output.fees.count, 1)
        XCTAssertEqual(try f.output.fees.first?.get().fee, "20")
    }

    func testOlderTonSubscriptionCannotRestoreAnObsoleteQuoteId() async throws {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton())
        await f.subscribe(); await f.subscribe()
        let old = try XCTUnwrap(f.service.listeners[0] as? TonTransferFeePresentationListener)
        let current = try XCTUnwrap(f.service.listeners[1] as? TonTransferFeePresentationListener)
        current.didReceiveTonFee(fee: 33, presentationID: "current")
        old.didReceiveTonFee(fee: 33, presentationID: "stale"); await f.settle()
        let accepted = await f.confirm(); XCTAssertTrue(accepted)
        XCTAssertEqual(f.service.confirmations.map(\.0), ["current"])
        XCTAssertEqual(f.output.fees.count, 1)
    }

    func testRefreshDuringTonAcknowledgementRejectsOldAcceptance() async throws {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton()); await f.quote()
        f.service.holdConfirmation = true
        let task = Task { await f.confirm() }
        await f.wait { f.service.heldConfirmation != nil }
        await f.subscribe()
        let continuation = try XCTUnwrap(f.service.heldConfirmation)
        f.service.heldConfirmation = nil; continuation.resume(returning: true)
        let accepted = await task.value; XCTAssertFalse(accepted)
    }

    func testReplacingEqualAmountTonQuoteWhileAcknowledgingRejectsOldAcceptance() async throws {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmRuntimeFixture.ton()); await f.quote(id: "old")
        f.service.holdConfirmation = true
        let task = Task { await f.confirm() }
        await f.wait { f.service.heldConfirmation != nil }
        await f.quote(id: "new")
        let continuation = try XCTUnwrap(f.service.heldConfirmation)
        f.service.heldConfirmation = nil; continuation.resume(returning: true)
        let accepted = await task.value; XCTAssertFalse(accepted)
    }

    func testSupersededDependencySuccessCannotInstallAnOlderFeeSubscription() async throws {
        let f = SendConfirmRuntimeFixture(); f.provider.hold = true
        f.interactor.refreshFee(); await f.wait { f.provider.pending.count == 1 }
        f.interactor.refreshFee(); await f.wait { f.provider.pending.count == 2 }
        let dependencies = try XCTUnwrap(f.provider.value)
        f.provider.pending[1].resume(returning: dependencies)
        await f.wait { f.service.listeners.count == 1 }
        f.provider.pending[0].resume(returning: dependencies)
        f.provider.pending.removeAll(); await f.settle(); await f.settle()
        XCTAssertEqual(f.service.listeners.count, 1)
    }

    func testSupersededDependencyFailureCannotEraseCurrentFee() async throws {
        let f = SendConfirmRuntimeFixture(); f.provider.hold = true
        f.interactor.refreshFee(); await f.wait { f.provider.pending.count == 1 }
        f.interactor.refreshFee(); await f.wait { f.provider.pending.count == 2 }
        try f.provider.pending[1].resume(returning: XCTUnwrap(f.provider.value))
        await f.wait { f.service.listeners.count == 1 }
        f.service.listeners[0].didReceiveFee(fee: 20); await f.settle()
        f.provider.pending[0].resume(throwing: NSError(domain: "stale-dependencies", code: 94))
        f.provider.pending.removeAll(); await f.settle(); await f.settle()
        XCTAssertEqual(f.output.fees.count, 1)
        XCTAssertEqual(try f.output.fees.first?.get().fee, "20")
    }
}
