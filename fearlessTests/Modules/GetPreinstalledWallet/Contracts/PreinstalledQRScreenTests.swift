import AVFoundation
@testable import fearless
import SoraFoundation
import UIKit
import XCTest

@MainActor
final class PreinstalledQRScreenTests: XCTestCase {
    private func screen(_ output: PreinstalledQRScreenOutput) throws -> GetPreinstalledWalletViewController {
        let screen = try GetPreinstalledWalletViewController(
            output: output, localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        screen.loadViewIfNeeded()
        return screen
    }

    func testNativeScreenLoadsPresenterOnceAndSuppliesItself() throws {
        let output = PreinstalledQRScreenOutput()
        let screen = try screen(output)
        screen.loadViewIfNeeded()
        XCTAssertEqual(output.events, ["load"])
        XCTAssertTrue(output.loadedView?.controller === screen)
        XCTAssertGreaterThan(screen.rootView.qrFrameView.windowSize.width, 0)
        XCTAssertEqual(screen.rootView.qrFrameView.windowPosition, CGPoint(x: 0.5, y: 0.47))
    }

    func testNativeGalleryAndBackButtonsForwardDistinctActions() throws {
        let output = PreinstalledQRScreenOutput()
        let screen = try screen(output)
        screen.rootView.addButton.sendActions(for: .touchUpInside)
        screen.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "gallery", "back"])
    }

    func testNativeAppearanceTransitionsForwardInOrder() throws {
        let output = PreinstalledQRScreenOutput()
        let screen = try screen(output)
        screen.beginAppearanceTransition(true, animated: false)
        screen.endAppearanceTransition()
        screen.beginAppearanceTransition(false, animated: false)
        screen.endAppearanceTransition()
        XCTAssertEqual(output.events, ["load", "willAppear", "didAppear", "willDisappear", "didDisappear"])
    }

    func testNativeCameraPreviewUsesExactInactiveSession() throws {
        let screen = try screen(PreinstalledQRScreenOutput())
        let session = AVCaptureSession()
        screen.didReceive(session: session)
        let preview = try XCTUnwrap(screen.rootView.qrFrameView.frameLayer as? AVCaptureVideoPreviewLayer)
        XCTAssertTrue(preview.session === session)
        XCTAssertEqual(preview.videoGravity, .resizeAspectFill)
        XCTAssertFalse(session.isRunning)
    }

    func testNewNativeMessageReplacesThePreviousMessage() throws {
        let screen = try screen(PreinstalledQRScreenOutput())
        screen.present(message: "First synthetic warning", animated: false)
        screen.present(message: "Replacement synthetic warning", animated: true)
        let done = expectation(description: "Both UI messages applied")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(screen.rootView.messageLabel.text, "Replacement synthetic warning")
        XCTAssertEqual(screen.rootView.messageLabel.alpha, 1)
        NSObject.cancelPreviousPerformRequests(withTarget: screen)
    }

    func testNativeLocalizationRebindsWithoutReloadingPresenter() throws {
        let output = PreinstalledQRScreenOutput()
        let screen = try screen(output)
        screen.rootView.locale = Locale(identifier: "fr")
        screen.applyLocalization()
        screen.rootView.layoutIfNeeded()
        XCTAssertEqual(screen.rootView.locale.languageCode, "en")
        XCTAssertEqual(output.events, ["load"])
    }
}
