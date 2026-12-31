import BigInt
@testable import fearless
import XCTest

final class SendWarningLifecycleTests: XCTestCase {
    func testProceedOpensConfirmationWithoutASecondContinueTap() throws {
        let fixture = try warningFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        proceed()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        XCTAssertEqual(fixture.router.confirmations.first?.amount, 850)
        XCTAssertEqual(fixture.router.confirmations.first?.receiverAddress, "recipient")
        XCTAssertTrue(fixture.view.sendAllEnabled)
    }

    func testRepeatedProceedCannotCreateDuplicateConfirmations() throws {
        let fixture = try warningFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        proceed()
        proceed()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testWarningForOldAmountCannotAuthorizeTheReplacementAmount() throws {
        let fixture = try warningFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        fixture.presenter.updateAmount(2)
        proceed()
        XCTAssertFalse(fixture.view.sendAllEnabled)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testWarningForPreviousRecipientCannotEnableSendAll() throws {
        let fixture = try warningFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        fixture.presenter.searchTextDidChanged("replacement")
        proceed()
        XCTAssertFalse(fixture.view.sendAllEnabled)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testWarningForPreviousAssetCannotChangeTheReplacementAsset() throws {
        let fixture = try warningFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        fixture.presenter.assetSelection(didCompleteWith: SendPresenterFixture.chainAsset(
            chainId: "other", symbol: "OTHER", precision: 4
        ), contextTag: nil)
        flush()
        proceed()
        XCTAssertFalse(fixture.view.sendAllEnabled)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testFeeFailureInvalidatesAnOpenWarning() throws {
        let fixture = try warningFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        proceed()
        XCTAssertFalse(fixture.view.sendAllEnabled)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testChangedBalanceInvalidatesAnOpenWarning() throws {
        let fixture = try warningFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        fixture.loadBalance(100)
        proceed()
        XCTAssertFalse(fixture.view.sendAllEnabled)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testChangedMinimumInvalidatesAnOpenWarning() throws {
        let fixture = try warningFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        fixture.presenter.didReceiveMinimumBalance(result: .success(200))
        proceed()
        XCTAssertFalse(fixture.view.sendAllEnabled)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testLatestContinueOwnsTheWarning() throws {
        let fixture = try warningFixture()
        let oldProceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        fixture.presenter.didTapContinueButton()
        let newProceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        oldProceed()
        XCTAssertFalse(fixture.view.sendAllEnabled)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        newProceed()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testCancelClearsAmountWithoutConfirming() throws {
        let fixture = try warningFixture()
        try XCTUnwrap(fixture.router.alerts.last?.actions.last?.handler)()
        flush()
        XCTAssertFalse(fixture.view.sendAllEnabled)
        XCTAssertEqual(fixture.view.inputModel?.decimalAmount, 0)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testMaximumChangesAmountAndRequiresARefreshedFee() throws {
        let fixture = try warningFixture()
        try XCTUnwrap(fixture.router.alerts.last?.actions.dropFirst().first?.handler)()
        flush()
        XCTAssertTrue(fixture.view.sendAllEnabled)
        XCTAssertEqual(fixture.view.inputModel?.decimalAmount, 9)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.confirmations.first?.amount, 900)
    }

    func testSameAddressProceedConfirmsTheCurrentRecipientOnce() throws {
        let fixture = try sameAddressFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        proceed()
        proceed()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        XCTAssertEqual(fixture.router.confirmations.first?.receiverAddress, "recipient")
    }

    func testOldSameAddressProceedCannotConfirmAfterRecipientChanges() throws {
        let fixture = try sameAddressFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        fixture.presenter.searchTextDidChanged("replacement")
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        proceed()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testOldSameAddressProceedCannotConfirmAfterAmountChanges() throws {
        let fixture = try sameAddressFixture()
        let proceed = try XCTUnwrap(fixture.router.alerts.last?.actions.first?.handler)
        fixture.presenter.updateAmount(2)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        proceed()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    private func sameAddressFixture() throws -> SendPresenterFixture {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.updateAmount(1)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.interactor.addressResult = .sameAddress("recipient")
        flush()
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.alerts.last?.actions.count, 1)
        return fixture
    }

    private func warningFixture() throws -> SendPresenterFixture {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.updateAmount(Decimal(string: "8.5") ?? 0)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didReceiveMinimumBalance(result: .success(100))
        flush()
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.alerts.last?.actions.count, 3)
        return fixture
    }

    private func flush() {
        let drained = expectation(description: "Queued presenter bindings")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }
}
