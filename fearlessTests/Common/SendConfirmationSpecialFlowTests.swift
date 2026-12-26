import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class SendConfirmationSpecialFlowTests: XCTestCase {
    func testSynchronousSetupPublishesReadyStateAfterAllDataArrives() throws {
        let fixture = try SendConfirmationFixture(startsImmediately: false)
        fixture.interactor.setupHandler = { fixture.ready() }
        fixture.presenter.setup()
        XCTAssertEqual(fixture.view.loading.last, false)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
    }

    func testTonXorlessTransferCannotBypassPendingFeeReadiness() throws {
        let asset = SendPresenterFixture.chainAsset(chainId: "ton", symbol: "TON", precision: 2)
        let fixture = try SendConfirmationFixture(asset: asset, xorless: true)
        XCTAssertTrue(asset.chain.isTonCompatibilityChain)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testXorlessTransferRetainsItsPreparedFeePath() throws {
        let fixture = try SendConfirmationFixture(xorless: true)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
    }

    func testXorlessTransferCannotSubmitTwiceWhilePending() throws {
        let fixture = try SendConfirmationFixture(xorless: true)
        fixture.presenter.didTapConfirmButton()
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
    }

    func testZeroXorlessAmountCannotSubmit() throws {
        let fixture = try SendConfirmationFixture(amount: 0, xorless: true)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
    }

    func testXorlessPreparedFeeRemainsVisibleAfterLocaleChange() throws {
        let fixture = try SendConfirmationFixture(
            feeViewModel: BalanceViewModel(amount: "0.1 TOK", price: nil), xorless: true
        )
        let loaded = expectation(description: "Localized XORless display")
        loaded.assertForOverFulfill = false
        fixture.view.onModel = { loaded.fulfill() }
        fixture.presenter.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de"))
        fixture.presenter.applyLocalization()
        wait(for: [loaded], timeout: 1)
        XCTAssertEqual(fixture.view.models.last?.feeAmountString, "0.1 TOK")
    }

    func testTonSubmissionWaitsForVisibleFeeAcknowledgement() throws {
        let fixture = try tonFixture()
        waitForFeePresentation(fixture) { fixture.ready() }
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
        XCTAssertEqual(fixture.interactor.feePresentations, [100])
        fixture.interactor.feeCompletions[0](true)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
    }

    func testRejectedTonFeeAcknowledgementCannotSubmit() throws {
        let fixture = try tonFixture()
        waitForFeePresentation(fixture) { fixture.ready() }
        fixture.interactor.feeCompletions[0](false)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
        XCTAssertEqual(fixture.view.loading.last, true)
    }

    func testAcknowledgementForOldTonFeeCannotAuthorizeNewQuote() throws {
        let fixture = try tonFixture()
        waitForFeePresentation(fixture) { fixture.ready(fee: 100) }
        waitForFeePresentation(fixture) {
            fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        }
        fixture.interactor.feeCompletions[0](true)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
        fixture.interactor.feeCompletions[1](true)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 1)
    }

    func testFeeFailureRevokesPendingTonAcknowledgement() throws {
        let fixture = try tonFixture()
        waitForFeePresentation(fixture) { fixture.ready() }
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        fixture.interactor.feeCompletions[0](true)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions, 0)
        XCTAssertEqual(fixture.view.loading.last, true)
    }

    private func tonFixture() throws -> SendConfirmationFixture {
        let asset = SendPresenterFixture.chainAsset(chainId: "ton", symbol: "TON", precision: 2)
        let fixture = try SendConfirmationFixture(asset: asset)
        fixture.interactor.holdsFeeAcknowledgement = true
        return fixture
    }

    private func waitForFeePresentation(_ fixture: SendConfirmationFixture, action: () -> Void) {
        let presented = expectation(description: "Rendered TON fee sent for acknowledgement")
        fixture.interactor.onFeePresentation = { presented.fulfill() }
        action()
        wait(for: [presented], timeout: 1)
        fixture.interactor.onFeePresentation = nil
    }
}
