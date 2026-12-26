@testable import fearless
import UIKit
import XCTest

@MainActor
final class PreinstalledQRImportTests: XCTestCase {
    private func drainMainQueue() {
        let done = expectation(description: "Queued QR result delivered")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testSetupConnectsActualPresenterToImportBoundary() throws {
        let f = try PreinstalledQRFixture()
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertTrue(f.input.output === f.presenter)
        XCTAssertTrue(f.input.requests.isEmpty)
    }

    func testMatchedHexBuildsExactPreinstalledWalletRequest() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        try f.assertRequest()
        XCTAssertTrue(f.router.proceeded.isEmpty)
    }

    func testExtractedAddressBuildsTheSameReviewedRequest() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleAddress(PreinstalledQRFixture.code)
        try f.assertRequest()
    }

    func testCaptureDelegateForwardsHexWithoutStartingCamera() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.qrCapture(service: f.service, didMatch: PreinstalledQRFixture.code)
        try f.assertRequest()
    }

    func testRepeatedCaptureWhileImportIsPendingCannotCreateAnotherWallet() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        f.presenter.handleAddress(PreinstalledQRFixture.code)
        f.presenter.qrCapture(service: f.service, didMatch: PreinstalledQRFixture.code)
        try f.assertRequest()
    }

    func testMalformedHexReportsFailureThenAllowsExplicitNewScan() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: "not-hex")
        drainMainQueue()
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertTrue(f.input.phrases.isEmpty)
        XCTAssertEqual(f.router.errors.count, 1)
        XCTAssertTrue(f.router.errors.first is AccountCreateError)
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        try f.assertRequest()
    }

    func testNonUTF8PayloadReportsFailureWithoutMnemonicOrImport() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleAddress("fffe")
        drainMainQueue()
        XCTAssertTrue(f.input.phrases.isEmpty)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.errors.count, 1)
    }

    func testRejectedMnemonicAllowsAnExplicitCorrectedScan() throws {
        let f = try PreinstalledQRFixture()
        f.input.rejectMnemonic = true
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        drainMainQueue()
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.errors.count, 1)
        f.input.rejectMnemonic = false
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        XCTAssertEqual(f.input.requests.count, 1)
        XCTAssertEqual(f.input.phrases, [PreinstalledQRFixture.phrase, PreinstalledQRFixture.phrase])
    }

    func testImportFailureAllowsAnExplicitRescanWithoutAutomaticRetry() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        let error = NSError(domain: "synthetic-import", code: 21)
        f.presenter.didReceiveAccountImport(error: error)
        XCTAssertEqual(f.input.requests.count, 1)
        XCTAssertEqual(f.router.errors.first as NSError?, error)
        XCTAssertTrue(f.router.proceeded.isEmpty)
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        XCTAssertEqual(f.input.requests.count, 2)
    }

    func testUnhandledImportFailurePresentsFallbackExactlyOnce() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        f.router.handledErrors = [false, true]
        let error = NSError(domain: "synthetic-import", code: 22)
        f.presenter.didReceiveAccountImport(error: error)
        XCTAssertEqual(f.router.errors.count, 2)
        XCTAssertEqual(f.router.errors.first as NSError?, error)
        XCTAssertTrue(f.router.errors.last is CommonError)
        XCTAssertTrue(f.router.errorViews.allSatisfy { $0?.controller === f.view })
    }

    func testSuccessfulPendingImportProceedsFromTheOwningScreen() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        f.presenter.didCompleteAccountImport()
        XCTAssertEqual(f.router.proceeded.count, 1)
        XCTAssertTrue(f.router.proceeded.first??.controller === f.view)
    }

    func testUnsolicitedCompletionCannotNavigate() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.didCompleteAccountImport()
        XCTAssertTrue(f.router.proceeded.isEmpty)
    }

    func testDuplicateCompletionCannotNavigateTwice() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        f.presenter.didCompleteAccountImport()
        f.presenter.didCompleteAccountImport()
        XCTAssertEqual(f.router.proceeded.count, 1)
    }

    func testReentrantCompletionIsConsumedBeforeRouting() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        f.router.onProceed = { [weak router = f.router, weak presenter = f.presenter] in
            router?.onProceed = nil
            presenter?.didCompleteAccountImport()
        }
        f.presenter.didCompleteAccountImport()
        XCTAssertEqual(f.router.proceeded.count, 1)
    }

    func testBackDismissesOwningScreenAndRejectsPendingCompletion() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        f.presenter.didTapBackButton()
        f.presenter.didCompleteAccountImport()
        XCTAssertEqual(f.router.dismissed.count, 1)
        XCTAssertTrue(f.router.dismissed.first??.controller === f.view)
        XCTAssertTrue(f.router.proceeded.isEmpty)
    }

    func testCaptureAfterBackCannotImportAnotherWallet() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.didTapBackButton()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertTrue(f.input.phrases.isEmpty)
    }

    func testQueuedInvalidPayloadAfterBackCannotPresentAnAlert() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: "bad-hex")
        f.presenter.didTapBackButton()
        drainMainQueue()
        XCTAssertTrue(f.router.errors.isEmpty)
        XCTAssertTrue(f.router.proceeded.isEmpty)
    }

    func testDetachedPresenterCannotStartWalletImport() throws {
        let f = try PreinstalledQRFixture(attach: false)
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertTrue(f.input.phrases.isEmpty)
    }

    func testPendingImportCannotNavigateThroughReplacementScreen() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        let replacement = PreinstalledQRView()
        f.presenter.didLoad(view: replacement)
        f.presenter.didCompleteAccountImport()
        XCTAssertTrue(f.router.proceeded.isEmpty)
    }

    func testPendingFailureCannotAlertAReplacementScreen() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        let replacement = PreinstalledQRView()
        f.presenter.didLoad(view: replacement)
        f.presenter.didReceiveAccountImport(error: NSError(domain: "synthetic-import", code: 23))
        XCTAssertTrue(f.router.errors.isEmpty)
    }

    func testBackDuringMnemonicValidationPreventsImport() throws {
        let f = try PreinstalledQRFixture()
        f.input.onCreate = { [weak presenter = f.presenter] in presenter?.didTapBackButton() }
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.router.dismissed.count, 1)
    }

    func testSynchronousImportCompletionStillBelongsToItsRequest() throws {
        let f = try PreinstalledQRFixture()
        f.input.onImport = { [weak presenter = f.presenter] in presenter?.didCompleteAccountImport() }
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        try f.assertRequest()
        XCTAssertEqual(f.router.proceeded.count, 1)
    }

    func testUnrelatedQRExtractionFailureCannotUnlockPendingWalletImport() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        f.presenter.handleQRService(error: NSError(domain: "synthetic-qr", code: 24))
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        try f.assertRequest()
    }

    func testCaptureAfterSuccessfulImportCannotCreateAnotherWallet() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        f.presenter.didCompleteAccountImport()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        try f.assertRequest()
        XCTAssertEqual(f.router.proceeded.count, 1)
    }

    func testReplacementDuringMnemonicValidationCannotImportOldReview() throws {
        let f = try PreinstalledQRFixture()
        let replacement = PreinstalledQRView()
        f.input.onCreate = { [weak presenter = f.presenter] in presenter?.didLoad(view: replacement) }
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertTrue(f.router.proceeded.isEmpty)
    }
}
