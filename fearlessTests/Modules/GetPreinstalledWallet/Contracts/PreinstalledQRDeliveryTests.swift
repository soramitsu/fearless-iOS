@testable import fearless
import UIKit
import XCTest

@MainActor
final class PreinstalledQRDeliveryTests: XCTestCase {
    func testBackgroundCameraMatchImportsOnMainQueue() throws {
        let f = try PreinstalledQRFixture()
        let imported = expectation(description: "Background camera result reaches import")
        f.input.onImport = {
            XCTAssertTrue(Thread.isMainThread, "The production camera delegate queue is not the UI queue")
            imported.fulfill()
        }
        let presenter = f.presenter
        let service = f.service
        let code = PreinstalledQRFixture.code
        DispatchQueue.global().async { presenter.qrCapture(service: service, didMatch: code) }
        wait(for: [imported], timeout: 3)
        try f.assertRequest()
    }

    func testReplacementDuringValidationAllowsExplicitNewReview() throws {
        let f = try PreinstalledQRFixture()
        let replacement = PreinstalledQRView()
        f.input.onCreate = { [weak presenter = f.presenter] in presenter?.didLoad(view: replacement) }
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        XCTAssertTrue(f.input.requests.isEmpty)
        f.input.onCreate = nil
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        XCTAssertEqual(f.input.requests.count, 1)
        XCTAssertEqual(f.input.phrases, [PreinstalledQRFixture.phrase, PreinstalledQRFixture.phrase])
        f.presenter.didCompleteAccountImport()
        XCTAssertEqual(f.router.proceeded.count, 1)
        XCTAssertTrue(f.router.proceeded.first??.controller === replacement)
    }

    func testRejectedCompletionAfterReplacementAllowsExplicitNewReview() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        let replacement = PreinstalledQRView()
        f.presenter.didLoad(view: replacement)
        f.presenter.didCompleteAccountImport()
        XCTAssertTrue(f.router.proceeded.isEmpty)
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        XCTAssertEqual(f.input.requests.count, 2)
        f.presenter.didCompleteAccountImport()
        XCTAssertEqual(f.router.proceeded.count, 1)
        XCTAssertTrue(f.router.proceeded.first??.controller === replacement)
    }

    func testUnsolicitedImportFailureCannotPresentAnAlert() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.didReceiveAccountImport(error: NSError(domain: "synthetic-unsolicited", code: 41))
        XCTAssertTrue(f.router.errors.isEmpty)
        XCTAssertTrue(f.input.requests.isEmpty)
    }

    func testQueuedCameraErrorCannotAlertAfterBack() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.qrCapture(service: f.service, didReceive: QRCaptureServiceError.deviceAccessRestricted)
        f.presenter.didTapBackButton()
        let drained = expectation(description: "Queued camera error checked")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertTrue(f.view.messages.isEmpty)
        XCTAssertTrue(f.router.settings.isEmpty)
    }

    func testQueuedCameraErrorCannotAlertReplacementScreen() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.qrCapture(service: f.service, didReceive: QRCaptureServiceError.deviceAccessRestricted)
        let replacement = PreinstalledQRView()
        f.presenter.didLoad(view: replacement)
        let drained = expectation(description: "Queued old-screen error checked")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertTrue(replacement.messages.isEmpty)
        XCTAssertTrue(f.view.messages.isEmpty)
        XCTAssertTrue(f.router.settings.isEmpty)
    }
}
