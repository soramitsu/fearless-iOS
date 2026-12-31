import XCTest
@testable import fearless

final class CrossChainValidationOwnershipTests: XCTestCase {
    private func pending() throws -> (CrossChainPresenterFixture, DataValidatingDelegate) {
        let gate = CrossChainValidationGate(); let fixture = try CrossChainPresenterFixture(gate: gate)
        try fixture.ready(); fixture.presenter.didTapContinueButton()
        return (fixture, try XCTUnwrap(gate.pending.last))
    }

    func testUnchangedRejectedAmountCanBeValidatedAgain() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready(amount: 99.9)
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.amountErrors, 1)
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.amountErrors, 2)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testUnchangedNonProceedableDepositWarningCanBeValidatedAgain() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didReceiveExistentialDeposit(result: .success(try XCTUnwrap(Decimal(101).toSubstrateAmount(precision: Int16(fixture.native.asset.precision)))))
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.alerts.count, 1)
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.alerts.count, 2)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testErrorAfterAcknowledgedWarningPermitsNewValidation() throws {
        let gate = CrossChainValidationGate(); let fixture = try CrossChainPresenterFixture(gate: gate)
        try fixture.ready()
        fixture.presenter.didReceiveExistentialDeposit(result: .success(try XCTUnwrap(Decimal(101).toSubstrateAmount(precision: Int16(fixture.native.asset.precision)))))
        fixture.presenter.didTapContinueButton()
        let first = try XCTUnwrap(gate.pending.last)
        first.didCompleteWarningHandling()
        XCTAssertEqual(fixture.router.alerts.count, 1)
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(gate.pending.count, 2)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testOldWarningCannotCompleteNewRevisionApproval() throws {
        let gate = CrossChainValidationGate(); let fixture = try CrossChainPresenterFixture(gate: gate)
        try fixture.ready(); fixture.presenter.didTapContinueButton()
        let first = try XCTUnwrap(gate.pending.last)
        fixture.update(7); try fixture.originFee(0.1); try fixture.destinationFee(0.2)
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(gate.pending.count, 2)
        let second = try XCTUnwrap(gate.pending.last)
        first.didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        second.didCompleteWarningHandling()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        first.didCompleteWarningHandling()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testCurrentApprovalOpensExactConfirmationOnce() throws {
        let (fixture, pending) = try pending(); pending.didCompleteWarningHandling(); pending
            .didCompleteWarningHandling()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        XCTAssertEqual(fixture.router.confirmations.first?.recipientAddress, fixture.recipient)
    }

    func testChangedAmountInvalidatesPendingApproval() throws {
        let (fixture, pending) = try pending(); fixture.update(7)
        try fixture.originFee(0.1); try fixture.destinationFee(0.2)
        pending.didCompleteWarningHandling(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testChangedRecipientInvalidatesPendingApproval() throws {
        let (fixture, pending) = try pending(); fixture.presenter.searchTextDidChanged("new-recipient")
        pending.didCompleteWarningHandling(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testChangedBalanceInvalidatesPendingApproval() throws {
        let (fixture, pending) = try pending(); try fixture.balance(0)
        pending.didCompleteWarningHandling(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testChangedFeeInvalidatesPendingApproval() throws {
        let (fixture, pending) = try pending(); try fixture.originFee(99)
        pending.didCompleteWarningHandling(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testFeeFailureInvalidatesPendingApproval() throws {
        let (fixture, pending) = try pending()
        fixture.presenter.didReceiveOriginFee(result: .failure(URLError(.timedOut)))
        pending.didCompleteWarningHandling(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testBackInvalidatesPendingApproval() throws {
        let (fixture, pending) = try pending(); fixture.presenter.didTapBackButton()
        pending.didCompleteWarningHandling(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testDestinationRebindInvalidatesPendingApproval() throws {
        let (fixture, pending) = try pending(); try fixture.ready()
        pending.didCompleteWarningHandling(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testRepeatedContinueCannotCreateTwoPendingApprovals() throws {
        let gate = CrossChainValidationGate(); let fixture = try CrossChainPresenterFixture(gate: gate)
        try fixture.ready(); fixture.presenter.didTapContinueButton(); fixture.presenter
            .didTapContinueButton()
        XCTAssertEqual(gate.pending.count, 1)
        for pending in gate.pending { pending.didCompleteWarningHandling() }
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testOldApprovalCannotAuthorizeAmountChangedAndRestored() throws {
        let (fixture, pending) = try pending(); fixture.update(7); fixture.update(2)
        try fixture.originFee(0.1); try fixture.destinationFee(0.2)
        pending.didCompleteWarningHandling(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }
}
