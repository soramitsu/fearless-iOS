import AVFoundation
@testable import fearless
import UIKit
import XCTest

@MainActor
final class PreinstalledQRPresentationTests: XCTestCase {
    private func drainMainQueue() {
        let done = expectation(description: "Queued capture notification delivered")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testAppearanceAndDisappearanceForwardScanningLifecycle() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.prepareAppearance()
        f.presenter.handleAppearance()
        XCTAssertEqual(f.input.starts, 1)
        XCTAssertEqual(f.input.stops, 0)
        f.presenter.prepareDismiss()
        f.presenter.handleDismiss()
        XCTAssertEqual(f.input.stops, 1)
        XCTAssertTrue(f.input.requests.isEmpty)
    }

    func testFirstCaptureSessionIsDeliveredOnceOnMainQueue() throws {
        let f = try PreinstalledQRFixture()
        let first = AVCaptureSession()
        f.presenter.qrCapture(service: f.service, didSetup: first)
        f.presenter.qrCapture(service: f.service, didSetup: AVCaptureSession())
        drainMainQueue()
        XCTAssertEqual(f.view.sessions.count, 1)
        XCTAssertTrue(f.view.sessions.first === first)
        XCTAssertFalse(first.isRunning)
    }

    func testInactiveScanDoesNotReplaceItsSessionOnLateSetup() throws {
        let f = try PreinstalledQRFixture()
        let first = AVCaptureSession()
        f.presenter.qrCapture(service: f.service, didSetup: first)
        drainMainQueue()
        f.presenter.prepareDismiss()
        f.presenter.qrCapture(service: f.service, didSetup: AVCaptureSession())
        drainMainQueue()
        f.presenter.handleAppearance()
        XCTAssertEqual(f.view.sessions.count, 1)
        XCTAssertTrue(f.view.sessions.first === first)
    }

    func testRestrictedCameraShowsLocalizedMessageOnlyOnce() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessRestricted)
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessRestricted)
        XCTAssertEqual(f.view.messages.count, 1)
        XCTAssertEqual(f.view.messages.first?.0, L10n.InvoiceScan.Error.cameraRestricted)
        XCTAssertEqual(f.view.messages.first?.1, true)
        XCTAssertTrue(f.router.settings.isEmpty)
    }

    func testPreviouslyDeniedCameraOffersSettingsFromOwningScreen() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessDeniedPreviously)
        XCTAssertEqual(f.router.settings.count, 1)
        XCTAssertEqual(f.router.settings.first?.0, L10n.InvoiceScan.Error.cameraRestrictedPreviously)
        XCTAssertEqual(f.router.settings.first?.1, L10n.InvoiceScan.Error.cameraTitle)
        XCTAssertTrue(f.router.settings.first?.2?.controller === f.view)
        XCTAssertTrue(f.view.messages.isEmpty)
    }

    func testNewCameraDenialDoesNotImmediatelyRepeatPermissionPrompt() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessDeniedNow)
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessDeniedPreviously)
        XCTAssertTrue(f.router.settings.isEmpty)
        XCTAssertTrue(f.view.messages.isEmpty)
    }

    func testActiveSessionIgnoresObsoleteCameraAuthorizationError() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.qrCapture(service: f.service, didSetup: AVCaptureSession())
        drainMainQueue()
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessDeniedPreviously)
        XCTAssertTrue(f.router.settings.isEmpty)
        XCTAssertTrue(f.view.messages.isEmpty)
    }

    func testCaptureErrorDelegateDeliversSamePermissionMessage() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.qrCapture(service: f.service, didReceive: QRCaptureServiceError.deviceAccessRestricted)
        drainMainQueue()
        XCTAssertEqual(f.view.messages.map(\.0), [L10n.InvoiceScan.Error.cameraRestricted])
    }

    func testGalleryActionRegistersPresenterAsBothNativeDelegates() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.activateImport()
        XCTAssertEqual(f.router.galleries.count, 1)
        XCTAssertTrue(f.router.galleries.first??.controller === f.view)
        XCTAssertTrue(f.router.galleryDelegate === f.presenter)
        XCTAssertTrue(f.router.pickerDelegate === f.presenter)
        XCTAssertTrue(f.input.images.isEmpty)
    }

    func testGallerySelectionExtractsOnlyTheFirstSelectedImage() throws {
        let f = try PreinstalledQRFixture()
        let first = UIImage()
        f.presenter.activateImport()
        try XCTUnwrap(f.router.galleryDelegate).didCompleteImageSelection(from: f.router, with: [first, UIImage()])
        XCTAssertEqual(f.input.images.count, 1)
        XCTAssertTrue(f.input.images.first === first)
        XCTAssertTrue(f.input.requests.isEmpty)
    }

    func testEmptyGallerySelectionDoesNotTriggerExtraction() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.activateImport()
        try XCTUnwrap(f.router.galleryDelegate).didCompleteImageSelection(from: f.router, with: [])
        XCTAssertTrue(f.input.images.isEmpty)
        XCTAssertTrue(f.input.requests.isEmpty)
    }

    func testRestrictedGalleryShowsItsOwnLocalizedMessage() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.didFail(in: f.router, with: ImageGalleryError.accessRestricted)
        XCTAssertEqual(f.view.messages.map(\.0), [L10n.InvoiceScan.Error.galleryRestricted])
        XCTAssertTrue(f.router.settings.isEmpty)
    }

    func testPreviouslyDeniedGalleryOffersGallerySettings() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.didFail(in: f.router, with: ImageGalleryError.accessDeniedPreviously)
        XCTAssertEqual(f.router.settings.count, 1)
        XCTAssertEqual(f.router.settings.first?.0, L10n.InvoiceScan.Error.galleryRestrictedPreviously)
        XCTAssertEqual(f.router.settings.first?.1, L10n.InvoiceScan.Error.galleryTitle)
        XCTAssertTrue(f.router.settings.first?.2?.controller === f.view)
    }

    func testNewAndUnknownGalleryDenialsDoNotPresentRedundantPrompts() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.didFail(in: f.router, with: ImageGalleryError.accessDeniedNow)
        f.presenter.didFail(in: f.router, with: ImageGalleryError.unknownAuthorizationStatus)
        XCTAssertTrue(f.router.settings.isEmpty)
        XCTAssertTrue(f.view.messages.isEmpty)
        XCTAssertTrue(f.router.errors.isEmpty)
    }

    func testUnrecognizedExtractionErrorShowsNoInfoAndKeepsScanningUsable() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.handleQRService(error: NSError(domain: "synthetic-extraction", code: 31))
        XCTAssertEqual(f.view.messages.map(\.0), [L10n.InvoiceScan.Error.noInfo])
        XCTAssertEqual(f.logger.errors.count, 1)
        f.presenter.handleMatched(code: PreinstalledQRFixture.code)
        try f.assertRequest()
    }

    func testNativePickerOriginalImageIsForwardedExactlyOnce() throws {
        let f = try PreinstalledQRFixture()
        let image = UIImage()
        f.presenter.activateImport()
        try XCTUnwrap(f.router.pickerDelegate).imagePickerController?(UIImagePickerController(), didFinishPickingMediaWithInfo: [.originalImage: image])
        XCTAssertEqual(f.input.images.count, 1)
        XCTAssertTrue(f.input.images.first === image)
    }

    func testNativePickerMissingImageAndCancellationDoNotImport() throws {
        let f = try PreinstalledQRFixture()
        let picker = UIImagePickerController()
        f.presenter.activateImport()
        let delegate = try XCTUnwrap(f.router.pickerDelegate)
        delegate.imagePickerController?(picker, didFinishPickingMediaWithInfo: [:])
        delegate.imagePickerControllerDidCancel?(picker)
        XCTAssertTrue(f.input.images.isEmpty)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertTrue(f.router.proceeded.isEmpty)
    }

    func testQueuedInitialCaptureSessionCannotBindAfterBack() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.qrCapture(service: f.service, didSetup: AVCaptureSession())
        f.presenter.didTapBackButton()
        drainMainQueue()
        XCTAssertTrue(f.view.sessions.isEmpty)
    }

    func testQueuedInitialCaptureSessionCannotBindThroughReplacementView() throws {
        let f = try PreinstalledQRFixture()
        f.presenter.qrCapture(service: f.service, didSetup: AVCaptureSession())
        let replacement = PreinstalledQRView()
        f.presenter.didLoad(view: replacement)
        drainMainQueue()
        XCTAssertTrue(replacement.sessions.isEmpty)
        XCTAssertTrue(f.view.sessions.isEmpty)
    }
}
