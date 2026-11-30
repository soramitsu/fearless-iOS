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
    func testWalletConnectWindowAcceptsBrowserHandoffAndImportedQR() async throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
        let window = app.windows["WalletConnect"]

        app.menuBars.menuBarItems["Wallet"].click()
        app.menuItems["WalletConnect…"].click()
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        window.buttons[XCUIIdentifierCloseWindow].click()

        // Target the built app without changing the Mac's preferred wc: handler.
        let testBundle = Bundle(for: Self.self).bundleURL
        let instance = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "jp.co.soramitsu.fearlesswallet")
            .compactMap(\.bundleURL).first { testBundle.path.hasPrefix($0.deletingLastPathComponent().path + "/") })
        let uri = "wc:" + String(repeating: "a", count: 64) + "@2?relay-protocol=irn&symKey=" + String(repeating: "b", count: 64) + "&expiryTimestamp=1"
        let browserURL = try XCTUnwrap(URL(string: "fearless://wc?uri=" + XCTUnwrap(uri.addingPercentEncoding(withAllowedCharacters: .alphanumerics))))
        // Browsers can hand off a Fearless link even when another wallet handles generic wc: links.
        let handlers = NSWorkspace.shared.urlsForApplications(toOpen: browserURL)
        XCTAssertTrue(handlers.contains { Bundle(url: $0)?.bundleIdentifier == "jp.co.soramitsu.fearlesswallet" })
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.allowsRunningApplicationSubstitution = false
        configuration.environment = app.launchEnvironment
        configuration.arguments = app.launchArguments
        _ = try await NSWorkspace.shared.open([browserURL], withApplicationAt: instance, configuration: configuration)
        let expired = window.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "This code expired", "This code expired")).firstMatch
        XCTAssertTrue(expired.waitForExistence(timeout: 20))

        app.terminate()
        _ = try await NSWorkspace.shared.open([browserURL], withApplicationAt: instance, configuration: configuration)
        XCTAssertTrue(expired.waitForExistence(timeout: 30), "A browser link must also reach the wallet on cold launch")
        XCTAssertTrue(window.buttons["Scan Screen…"].exists)
        XCTAssertTrue(window.buttons["Open Fearless Wallet"].exists)
        app.activate()

        let qr = CIFilter.qrCodeGenerator()
        qr.message = Data(uri.replacingOccurrences(of: "&expiryTimestamp=1", with: "").utf8)
        let pixels = try XCTUnwrap(qr.outputImage).transformed(by: .init(scaleX: 8, y: 8))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fearless-qr-" + UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try CIContext().writePNGRepresentation(of: pixels, to: file, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        window.buttons["Open QR Image…"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(file.path)
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        let paired = window.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Pairing link ready", "Pairing link ready"))
        XCTAssertTrue(paired.firstMatch.waitForExistence(timeout: 20))
    }

    func testFirstLaunchShowsOnboardingWindow() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "main window did not appear")
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, 800)
    }
}
