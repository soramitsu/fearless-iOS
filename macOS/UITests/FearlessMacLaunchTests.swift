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
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)",
                                "-NSNavLastRootDirectory", FileManager.default.temporaryDirectory.path]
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
        let instance = try runningTestApplication()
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
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(String(UUID().uuidString.prefix(8)) + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try CIContext().writePNGRepresentation(of: pixels, to: file, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        chooseQRImage(file, in: window)
        let paired = window.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Pairing link ready", "Pairing link ready"))
        XCTAssertTrue(paired.firstMatch.waitForExistence(timeout: 20))
    }

    @MainActor
    private func chooseQRImage(_ file: URL, in window: XCUIElement) {
        app.activate()
        window.buttons["Open QR Image…"].click()
        let panel = app.sheets["open-panel"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 15))
        let filename = file.deletingPathExtension().lastPathComponent
        let row = panel.textFields.matching(NSPredicate(format: "value == %@ OR value == %@", filename, file.lastPathComponent)).firstMatch
        if row.waitForExistence(timeout: 3) {
            row.click()
        } else {
            panel.typeKey("g", modifierFlags: [.command, .shift])
            let path = panel.textFields["PathTextField"]
            XCTAssertTrue(path.waitForExistence(timeout: 10))
            path.typeKey("a", modifierFlags: .command)
            path.typeText(file.path)
            path.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(path.waitForNonExistence(timeout: 10))
        }
        let open = panel.buttons["OKButton"]
        XCTAssertTrue(open.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        open.click()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 15))
    }

    @MainActor
    private func runningTestApplication() throws -> URL {
        let testBundle = Bundle(for: Self.self).bundleURL
        return try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "jp.co.soramitsu.fearlesswallet")
            .compactMap(\.bundleURL).first { testBundle.path.hasPrefix($0.deletingLastPathComponent().path + "/") })
    }

    @MainActor
    func testIrohaBrowserHandoffAndQRImageUseTheConnectionWindow() async throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
        let instance = try runningTestApplication()
        let window = app.windows["Iroha Connect"]
        let fixture = "irohaconnect://connect?" +
            "sid=yjnfVXnZeSYGYZRtmaP7falZC6w04-qu9eQ-9dBsDvQ&" +
            "network_id=hash%3A82531CE8EAE8BFF6BEECA4698BFD13A3BC8BEC5F0EE0D23D428C97FC17AB0F3B%233E94&" +
            "app_pk=ew1H2TQn-DERYHgcfHM_2J-IlwrvSQ2KoO4ZpMuKGxQ&" +
            "nonce=EREREREREREREREREREREQ&v=1&role=wallet&node=https%3A%2F%2Ftaira.sora.org&" +
            "token=IiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI&relay=REREREREREREREREREREREREREREREREREREREREREQ"
        let types = try XCTUnwrap(Bundle(url: instance)?.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        for scheme in ["iroha", "irohaconnect", "fearless"] {
            XCTAssertTrue(schemes.contains(scheme))
            let link = try XCTUnwrap(URL(string: fixture.replacingOccurrences(of: "irohaconnect:", with: scheme + ":")))
            _ = try await NSWorkspace.shared.open([link], withApplicationAt: instance, configuration: .init())
            XCTAssertTrue(window.buttons["Cancel Pairing"].waitForExistence(timeout: 15))
            window.buttons["Cancel Pairing"].click()
        }
        XCTAssertTrue(window.buttons["Scan Screen…"].exists)
        XCTAssertTrue(window.buttons["Open Fearless Wallet"].exists)

        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(fixture.utf8)
        let qr = try XCTUnwrap(generator.outputImage).transformed(by: .init(scaleX: 6, y: 6))
        let canvas = qr.composited(over: CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -24, dy: -24)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(String(UUID().uuidString.prefix(8)) + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try CIContext().writePNGRepresentation(of: canvas, to: file, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        chooseQRImage(file, in: window)
        XCTAssertTrue(window.buttons["Cancel Pairing"].waitForExistence(timeout: 15))
    }

    func testFirstLaunchShowsOnboardingWindow() throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "main window did not appear")
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, 800)
    }
}
