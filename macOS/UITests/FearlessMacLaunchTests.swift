import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import XCTest

/// Launches the real app (live engine) against a throwaway wallet store.
final class FearlessMacLaunchTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["FEARLESS_STORAGE_PROFILE"] = "uitest-" + UUID().uuidString.prefix(8)
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)"]
    }

    override func tearDownWithError() throws {
        app.terminate()
    }

    @MainActor
    func testSolanaWebsiteWindowAcceptsBrowserHandoffAndImportedQR() async throws {
        app.launch()
        let create = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Create a New Wallet")).firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 30))
        create.click()
        let fields = app.secureTextFields
        XCTAssertTrue(fields.firstMatch.waitForExistence(timeout: 10))
        for index in 0..<2 {
            fields.element(boundBy: index).click()
            fields.element(boundBy: index).typeText("Orbit-Test-Password-2026")
        }
        app.buttons["Continue"].click()
        if app.buttons["Not Now"].waitForExistence(timeout: 3) { app.buttons["Not Now"].click() }
        let later = app.buttons["Back Up Later"]
        XCTAssertTrue(later.waitForExistence(timeout: 30))
        let enabled = NSPredicate(format: "enabled == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: later)], timeout: 30), .completed)
        later.click()
        let finish = app.buttons["Create Wallet"]
        XCTAssertTrue(finish.waitForExistence(timeout: 30))
        finish.click()
        let button = app.buttons["Solana Websites"]
        XCTAssertTrue(button.waitForExistence(timeout: 30))
        button.click()
        let window = app.windows["Solana Websites"]
        XCTAssertTrue(window.buttons["Scan a Window…"].waitForExistence(timeout: 15))
        window.buttons[XCUIIdentifierCloseWindow].click()

        // Target the built app without changing the Mac's preferred wc: handler.
        let instance = try XCTUnwrap(NSRunningApplication(processIdentifier: app.processID)?.bundleURL)
        let uri = "wc:" + String(repeating: "a", count: 64) + "@2?relay-protocol=irn&symKey=" + String(repeating: "b", count: 64) + "&expiryTimestamp=1"
        let browserURL = try XCTUnwrap(URL(string: "fearless://wc?uri=" + XCTUnwrap(uri.addingPercentEncoding(withAllowedCharacters: .alphanumerics))))
        _ = try await NSWorkspace.shared.open([browserURL], withApplicationAt: instance, configuration: .init())
        XCTAssertTrue(window.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "This code expired")).firstMatch.waitForExistence(timeout: 15))

        let qr = CIFilter.qrCodeGenerator()
        qr.message = Data("https://example.org".utf8)
        let pixels = try XCTUnwrap(qr.outputImage).transformed(by: .init(scaleX: 8, y: 8))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fearless-qr-" + UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try CIContext().writePNGRepresentation(of: pixels, to: file, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        window.buttons["Open QR Image…"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(file.path)
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(window.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No WalletConnect QR code")).firstMatch.waitForExistence(timeout: 20))
    }

    func testFirstLaunchShowsOnboardingWindow() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "main window did not appear")
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, 800)
    }
}
