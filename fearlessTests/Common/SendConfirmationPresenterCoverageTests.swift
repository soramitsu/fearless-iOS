import BigInt
import SSFModels
import SoraFoundation
import XCTest
@testable import fearless

final class SendConfirmationPresenterCoverageTests: XCTestCase {
    func testSetupBindsTransferAmountAndBothAddresses() throws {
        let fixture = try SendConfirmationFixture()
        waitForModel(fixture)
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertEqual(fixture.view.models.last?.amountString, "1.25 TOK")
        XCTAssertEqual(fixture.view.models.last?.receiverAddressString, "recipient")
        XCTAssertFalse(fixture.view.models.last?.senderAddressString.isEmpty ?? true)
    }

    func testLocaleChangeReformatsTheDisplayedConfirmationAmount() throws {
        let fixture = try SendConfirmationFixture()
        waitForModel(fixture)
        fixture.presenter.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de"))
        fixture.presenter.applyLocalization()
        waitForModel(fixture)
        XCTAssertTrue(fixture.view.models.last?.amountString.contains("1,25") == true)
    }

    func testValidTransferStartsOneSubmission() throws {
        let fixture = try SendConfirmationFixture()
        fixture.ready()
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
        XCTAssertEqual(fixture.view.starts, 1)
    }

    func testRepeatedConfirmWhileSubmittingDoesNotSubmitTwice() throws {
        let fixture = try SendConfirmationFixture()
        fixture.ready()
        fixture.presenter.didTapConfirmButton()
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
        XCTAssertEqual(fixture.view.starts, 1)
    }

    func testMissingFeeCannotBeTreatedAsAFreeTransfer() throws {
        let fixture = try SendConfirmationFixture()
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 1000)),
            for: fixture.asset
        )
        fixture.presenter.didReceiveMinimumBalance(result: .success(1))
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testPreviouslyFormattedFeeDoesNotAuthorizeBeforeAFreshRawQuote() throws {
        let fixture = try SendConfirmationFixture(feeViewModel: BalanceViewModel(amount: "1 TOK", price: nil))
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 1000)),
            for: fixture.asset
        )
        fixture.presenter.didReceiveMinimumBalance(result: .success(1))
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testAuthorizationRechecksTheAvailableBalanceBeforeSubmission() throws {
        let authorizer = RecordingSubmissionAuthorizer()
        let fixture = try SendConfirmationFixture(authorizer: authorizer)
        fixture.ready()
        fixture.presenter.didTapConfirmButton()
        let accept = try XCTUnwrap(authorizer.completions.first)
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 1)), for: fixture.asset)
        accept(true)
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testReplacedFeeCannotRecoverAnAlreadyOpenedAuthorization() throws {
        let authorizer = RecordingSubmissionAuthorizer()
        let fixture = try SendConfirmationFixture(authorizer: authorizer)
        fixture.ready()
        fixture.presenter.didTapConfirmButton()
        let accept = try XCTUnwrap(authorizer.completions.first)
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        accept(true)
        XCTAssertEqual(fixture.interactor.submissions, 0)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(authorizer.completions.count, 2)
        try XCTUnwrap(authorizer.completions.last)(true)
        XCTAssertEqual(fixture.interactor.submissions, 1)
    }

    func testKnownZeroFeeCanBeSubmitted() throws {
        let fixture = try SendConfirmationFixture()
        fixture.ready(fee: 0)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
    }

    func testZeroAmountCannotBeSubmitted() throws {
        let fixture = try SendConfirmationFixture(amount: 0)
        fixture.ready()
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testAmountAndFeeAboveBalanceCannotBeSubmitted() throws {
        let fixture = try SendConfirmationFixture(amount: 950)
        fixture.ready()
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testExactAmountPlusFeeBalanceIsAccepted() throws {
        let fixture = try SendConfirmationFixture(amount: 900)
        fixture.ready()
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
    }

    func testFeeFailureInvalidatesThePreviousQuoteBeforeSubmission() throws {
        let fixture = try SendConfirmationFixture()
        fixture.ready()
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testFeeFailureRemovesPreviousDisplayedQuote() throws {
        let fixture = try SendConfirmationFixture()
        fixture.ready()
        waitForModel(fixture)
        XCTAssertFalse(fixture.view.models.last?.feeAmountString.isEmpty ?? true)
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        waitForModel(fixture)
        XCTAssertEqual(fixture.view.models.last?.feeAmountString, "")
    }

    func testFailedSubmissionCanBeRetriedAfterFreshValidation() throws {
        let fixture = try SendConfirmationFixture()
        fixture.ready()
        fixture.presenter.didTapConfirmButton()
        fixture.presenter.didTransfer(result: .failure(URLError(.timedOut)))
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 2)
        XCTAssertEqual(fixture.view.stops, 1)
    }

    func testSuccessfulSubmissionCannotBeRepeated() throws {
        let fixture = try SendConfirmationFixture()
        fixture.ready()
        fixture.presenter.didTapConfirmButton()
        fixture.presenter.didTransfer(result: .success("submitted-hash"))
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
        XCTAssertEqual(fixture.router.successHashes, ["submitted-hash"])
    }

    func testNativeTipDisplayUsesNativePrecisionOnTokenTransfer() throws {
        let fixture = try SendConfirmationFixture(asset: SendConfirmationFixture.mixedAsset(), tip: 10000)
        waitForModel(fixture)
        XCTAssertEqual(fixture.view.models.last?.tipAmountString, "1 NAT")
    }

    func testTipFiatValueUsesTheNativeAssetPrice() throws {
        let fixture = try SendConfirmationFixture(
            asset: SendConfirmationFixture.mixedAssetWithPrices(),
            tip: 10000
        )
        waitForModel(fixture)
        XCTAssertEqual(fixture.view.models.last?.tipPriceString, fixture.wallet.selectedCurrency.symbol + "2")
    }

    func testTokenTransferRequiresItsOwnNativeFeeBalance() throws {
        let fixture = try SendConfirmationFixture(asset: SendConfirmationFixture.mixedAsset(), amount: 100)
        fixture.ready(balance: 1000, fee: 20000)
        let native = try XCTUnwrap(fixture.interactor.getFeePaymentChainAsset(for: fixture.asset))
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: native)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testUnrelatedUtilityBalanceCannotAuthorizeTheTokenFee() throws {
        let fixture = try SendConfirmationFixture(asset: SendConfirmationFixture.mixedAsset(), amount: 100)
        fixture.ready(balance: 1000, fee: 20000)
        let native = try XCTUnwrap(fixture.interactor.getFeePaymentChainAsset(for: fixture.asset))
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: native)
        let unrelated = SendPresenterFixture.chainAsset(chainId: "unrelated", symbol: "OTHER", precision: 4)
        fixture.presenter.didReceiveAccountInfo(
            result: .success(AccountInfo(ethBalance: 999_999)),
            for: unrelated
        )
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testTokenTransferTipIsIncludedInNativeFeeValidation() throws {
        let fixture = try SendConfirmationFixture(
            asset: SendConfirmationFixture.mixedAsset(),
            amount: 100,
            tip: 10000
        )
        fixture.ready(balance: 1000, fee: 20000)
        let native = try XCTUnwrap(fixture.interactor.getFeePaymentChainAsset(for: fixture.asset))
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 25000)), for: native)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 30000)), for: native)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
    }

    func testBackAndScamWarningRouteThroughTheCurrentScreen() throws {
        let fixture = try SendConfirmationFixture()
        fixture.presenter.didTapBackButton()
        fixture.presenter.didTapScamWarningButton()
        XCTAssertEqual(fixture.router.closed, 1)
        XCTAssertEqual(fixture.router.alerts.count, 1)
        XCTAssertTrue(fixture.router.alerts.first?.message?.contains("TOK") == true)
    }

    func testHandledSubmissionErrorDoesNotAlsoShowGenericFailure() throws {
        let fixture = try SendConfirmationFixture()
        fixture.router.handlesErrors = true
        fixture.presenter.didTransfer(result: .failure(URLError(.timedOut)))
        XCTAssertEqual(fixture.router.errors.count, 1)
        XCTAssertEqual(fixture.router.fallbackErrors, 0)
    }

    func testUnhandledSubmissionErrorShowsGenericFailure() throws {
        let fixture = try SendConfirmationFixture()
        fixture.presenter.didTransfer(result: .failure(URLError(.timedOut)))
        XCTAssertEqual(fixture.router.errors.count, 1)
        XCTAssertEqual(fixture.router.fallbackErrors, 1)
    }

    private func waitForModel(_ fixture: SendConfirmationFixture) {
        let loaded = expectation(description: "Confirmation view model")
        loaded.assertForOverFulfill = false
        fixture.view.onModel = { loaded.fulfill() }
        wait(for: [loaded], timeout: 1)
        fixture.view.onModel = nil
    }
}
