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
        let uri = "wc:" + String(repeating: "a", count: 64) + "@2?relay-protocol=irn&symKey=" + String(repeating: "b", count: 64) + "&expiryTimestamp=1"
        let browserURL = try XCTUnwrap(URL(string: "fearless://wc?uri=" + XCTUnwrap(uri.addingPercentEncoding(withAllowedCharacters: .alphanumerics))))
        try await checkWebsiteHandoff(title: "WalletConnect", browserURL: browserURL, expectedError: "This code expired",
                                      qrLink: uri.replacingOccurrences(of: "&expiryTimestamp=1", with: ""), expectedNotice: "Pairing link ready")
    }

    @MainActor
    func testTonConnectWindowAcceptsBrowserHandoffAndImportedQR() async throws {
        let browserURL = try XCTUnwrap(URL(string: "fearless-tc://?v=1"))
        var parts = try XCTUnwrap(URLComponents(string: "tc://"))
        let request = #"{"manifestUrl":"https://example.org/tonconnect-manifest.json","items":[{"name":"ton_addr"}]}"#
        parts.queryItems = [.init(name: "v", value: "2"), .init(name: "id", value: String(repeating: "a", count: 64)),
                            .init(name: "r", value: request)]
        try await checkWebsiteHandoff(title: "TON Connect", browserURL: browserURL, expectedError: "TON Connect v2",
                                      qrLink: XCTUnwrap(parts.string), expectedNotice: "TON Connect link ready")
    }

    @MainActor
    private func checkWebsiteHandoff(title: String, browserURL: URL, expectedError: String, qrLink: String, expectedNotice: String) async throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
        let window = app.windows["Website Connections"]

        if title == "WalletConnect" {
            app.menuBars.menuBarItems["Wallet"].click()
            app.menuItems["Connect Website…"].click()
            XCTAssertTrue(window.waitForExistence(timeout: 10))
            XCTAssertTrue(window.buttons["Paste Link"].exists)
            XCTAssertTrue(window.staticTexts["TON Connect"].exists)
            XCTAssertTrue(window.staticTexts["Iroha Connect"].exists)
            window.buttons[XCUIIdentifierCloseWindow].click()
            app.typeKey("k", modifierFlags: .command)
            XCTAssertTrue(window.waitForExistence(timeout: 10))
            window.buttons[XCUIIdentifierCloseWindow].click()
        }
        // Target the built app without changing the Mac’s preferred link handler.
        let instance = try runningTestApplication()
        // Browsers can hand off a Fearless link even when another wallet handles generic wc: links.
        let handlers = NSWorkspace.shared.urlsForApplications(toOpen: browserURL)
        XCTAssertTrue(handlers.contains { Bundle(url: $0)?.bundleIdentifier == "jp.co.soramitsu.fearlesswallet" })
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.allowsRunningApplicationSubstitution = false
        configuration.environment = app.launchEnvironment
        configuration.arguments = app.launchArguments
        _ = try await NSWorkspace.shared.open([browserURL], withApplicationAt: instance, configuration: configuration)
        let feedback = window.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", expectedError, expectedError)).firstMatch
        XCTAssertTrue(feedback.waitForExistence(timeout: 20))

        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15))
        // Have XCTest launch the target with the URL and the same throwaway
        // environment. A separate LaunchServices launch can lose the profile.
        app.open(browserURL)
        XCTAssertTrue(feedback.waitForExistence(timeout: 30), "A browser link must also reach the wallet on cold launch")
        XCTAssertTrue(window.buttons["Scan Screen…"].exists)
        XCTAssertTrue(window.buttons["Open Fearless Wallet"].exists)
        app.activate()

        let qr = CIFilter.qrCodeGenerator()
        qr.message = Data(qrLink.utf8)
        let pixels = try XCTUnwrap(qr.outputImage).transformed(by: .init(scaleX: 8, y: 8))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(String(UUID().uuidString.prefix(8)) + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try CIContext().writePNGRepresentation(of: pixels, to: file, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        chooseQRImage(file, in: window)
        let paired = window.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", expectedNotice, expectedNotice))
        XCTAssertTrue(paired.firstMatch.waitForExistence(timeout: 20))
    }

    /// Optional end-to-end check against the public TON demo manifest and an independently running SDK peer.
    @MainActor
    func testTonProofWithLiveSDKPeer() async throws {
        guard let path = ProcessInfo.processInfo.environment["FEARLESS_TON_SDK_LINK_FILE"] else {
            throw XCTSkip("Requires a disposable TON Connect SDK peer")
        }
        let link = try String(contentsOfFile: path, encoding: .utf8)
        let uri = try XCTUnwrap(URL(string: link))
        let query = try XCTUnwrap(URLComponents(url: uri, resolvingAgainstBaseURL: false)?.queryItems)
        let payload = try XCTUnwrap(query.first { $0.name == "r" }?.value)
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
        XCTAssertEqual(uri.scheme, "fearless-tc")
        XCTAssertEqual(wire["manifestUrl"] as? String, "https://ton-connect.github.io/demo-dapp-with-react-ui/tonconnect-manifest.json")

        let password = try createDisposablePhraseWallet()
        let main = app.windows["main"]
        let sidebar = main.buttons["Connect Website"]
        let instance = try runningTestApplication()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.allowsRunningApplicationSubstitution = false
        configuration.environment = app.launchEnvironment
        configuration.arguments = app.launchArguments
        _ = try await NSWorkspace.shared.open([uri], withApplicationAt: instance, configuration: configuration)
        let web = app.windows["Website Connections"]
        let sign = web.buttons["Sign In and Connect"]
        XCTAssertTrue(sign.waitForExistence(timeout: 45))
        XCTAssertTrue(web.staticTexts["ton-connect.github.io"].exists)
        web.secureTextFields["App password"].click()
        web.secureTextFields["App password"].typeText(password)
        sign.click()
        XCTAssertTrue(web.buttons["Disconnect"].waitForExistence(timeout: 45))

        // Restart and unlock the same isolated profile before ending the persisted session.
        app.terminate()
        app.launch()
        let unlock = main.secureTextFields["App password"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 25))
        unlock.click()
        unlock.typeText(password)
        main.buttons["Unlock"].click()
        XCTAssertTrue(sidebar.waitForExistence(timeout: 30))
        sidebar.click()
        let disconnect = web.buttons["Disconnect"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 20))
        disconnect.click()
        XCTAssertTrue(web.staticTexts["Website disconnected."].waitForExistence(timeout: 30))
    }

    /// Browser fixtures contain screenshots or the exact link from a named wallet picker.
    /// A browser observer acknowledges each address and network before the wallet disconnects.
    @MainActor
    func testTonWebsiteQRWithLiveBrowsers() async throws {
        guard let path = ProcessInfo.processInfo.environment["FEARLESS_TON_BROWSER_FIXTURES"] else {
            throw XCTSkip("Requires live browser QR images and an independent browser observer.")
        }
        struct Website: Decodable {
            let id: String
            let domain: String
            let network: String
            let proof: Bool
            let deepLink: Bool?
            let fixedNetwork: Bool?
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let websites = try JSONDecoder().decode([Website].self, from: Data(contentsOf: folder.appending(path: "sites.json")))
        XCTAssertFalse(websites.isEmpty)
        if let option = app.launchArguments.firstIndex(of: "-NSNavLastRootDirectory") {
            app.launchArguments[option + 1] = folder.path
        }
        let password = try createDisposablePhraseWallet()
        let web = app.windows["Website Connections"]
        app.windows["main"].buttons["Connect Website"].click()
        for site in websites {
            let fixture = folder.appending(path: site.id + (site.deepLink == true ? ".url" : ".png"))
            NSLog("TON_NATIVE_READY %@", site.id)
            let readyDeadline = Date.now.addingTimeInterval(60)
            while !FileManager.default.fileExists(atPath: fixture.path), Date.now < readyDeadline {
                try await Task.sleep(for: .milliseconds(200))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path), "Missing browser handoff for " + site.domain)
            if site.deepLink == true {
                let link = try String(contentsOf: fixture, encoding: .utf8)
                let url = try XCTUnwrap(URL(string: link))
                XCTAssertEqual(url.scheme, "fearless-tc")
                let instance = try runningTestApplication()
                XCTAssertTrue(NSWorkspace.shared.urlsForApplications(toOpen: url).contains(instance))
                let config = NSWorkspace.OpenConfiguration()
                config.allowsRunningApplicationSubstitution = false
                config.environment = app.launchEnvironment
                config.arguments = app.launchArguments
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: instance, configuration: config)
            } else {
                chooseQRImage(fixture, in: web)
            }
            let domain = web.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", site.domain, site.domain)).firstMatch
            XCTAssertTrue(domain.waitForExistence(timeout: 30), site.id)
            if site.fixedNetwork == true {
                XCTAssertTrue(web.staticTexts[site.network == "-3" ? "Testnet" : "Mainnet"].exists)
            } else if site.network == "-3" {
                let testnet = web.radioButtons["Testnet"]
                XCTAssertTrue(testnet.waitForExistence(timeout: 8))
                testnet.click()
            }
            let allow = web.buttons[site.proof ? "Sign In and Connect" : "Allow Connection"]
            XCTAssertTrue(allow.waitForExistence(timeout: 15), site.id)
            if site.proof {
                let field = web.secureTextFields["App password"]
                field.click()
                field.typeText(password)
            }
            allow.click()
            let disconnect = web.buttons["Disconnect"]
            XCTAssertTrue(disconnect.waitForExistence(timeout: 45), site.id)
            let addressText = web.staticTexts.matching(NSPredicate(format: "value MATCHES %@ OR label MATCHES %@", "0:[0-9a-fA-F]{64}", "0:[0-9a-fA-F]{64}")).firstMatch
            XCTAssertTrue(addressText.waitForExistence(timeout: 8), site.id)
            let address = (addressText.value as? String) ?? addressText.label
            NSLog("TON_NATIVE_APPROVED %@ %@", site.id, address)
            let result = folder.appending(path: site.id + ".observed")
            let deadline = Date.now.addingTimeInterval(70)
            while !FileManager.default.fileExists(atPath: result.path), Date.now < deadline {
                try await Task.sleep(for: .milliseconds(250))
            }
            disconnect.click()
            XCTAssertTrue(web.staticTexts["Website disconnected."].waitForExistence(timeout: 35), site.id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: result.path), "The browser did not recognize the wallet on " + site.domain)
            NSLog("TON_NATIVE_DISCONNECTED %@", site.id)
        }
    }

    @MainActor
    private func createDisposablePhraseWallet() throws -> String {
        let password = "Test-" + UUID().uuidString
        app.launch()
        let main = app.windows["main"]
        let create = main.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", "Create a New Wallet", "Create a New Wallet")).firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 30))
        create.click()
        for label in ["Password", "Confirm password"] {
            let field = main.secureTextFields[label]
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            field.click()
            field.typeText(password)
        }
        main.buttons["Continue"].click()
        let skip = main.buttons["Back Up Later"]
        if !skip.waitForExistence(timeout: 4), main.buttons["Not Now"].exists { main.buttons["Not Now"].click() }
        XCTAssertTrue(skip.waitForExistence(timeout: 20))
        skip.click()
        let finish = main.buttons["Create Wallet"]
        XCTAssertTrue(finish.waitForExistence(timeout: 20))
        finish.click()
        let sidebar = main.buttons["Connect Website"]
        XCTAssertTrue(sidebar.waitForExistence(timeout: 30))
        return password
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
        let products = Bundle.main.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent()
        let target = products.appendingPathComponent("Fearless.app", isDirectory: true)
        XCTAssertEqual(Bundle(url: target)?.bundleIdentifier, "jp.co.soramitsu.fearlesswallet")
        return target
    }

    @MainActor
    func testIrohaBrowserHandoffAndQRImageUseTheConnectionWindow() async throws {
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
        let instance = try runningTestApplication()
        let window = app.windows["Website Connections"]
        func fixture(scheme: String, node: String, networkID: String, sid: String) throws -> URL {
            var link = URLComponents()
            link.scheme = scheme
            link.host = "connect"
            link.queryItems = [
                URLQueryItem(name: "sid", value: sid), URLQueryItem(name: "network_id", value: networkID),
                URLQueryItem(name: "app_pk", value: "ew1H2TQn-DERYHgcfHM_2J-IlwrvSQ2KoO4ZpMuKGxQ"),
                URLQueryItem(name: "nonce", value: "EREREREREREREREREREREQ"), URLQueryItem(name: "v", value: "1"),
                URLQueryItem(name: "role", value: "wallet"), URLQueryItem(name: "node", value: "https://" + node),
                URLQueryItem(name: "token", value: "IiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI"),
                URLQueryItem(name: "relay", value: "REREREREREREREREREREREREREREREREREREREREREQ")
            ]
            return try XCTUnwrap(link.url)
        }
        let minamoto = try fixture(scheme: "irohaconnect", node: "minamoto.sora.org",
            networkID: "hash:92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3#FE85",
            sid: "kyHxW9CQDbITIuKDCD-acERtuu_2dgidKXKil0kKmv0")
        let taira = try fixture(scheme: "iroha", node: "taira.sora.org",
            networkID: "hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774",
            sid: "AmTA6hpVeJeYeLqmZ-aowogb985j4chD5RyLDuFD6fE")
        var targeted = try XCTUnwrap(URLComponents(url: minamoto, resolvingAgainstBaseURL: false))
        targeted.scheme = "fearless"
        let types = try XCTUnwrap(Bundle(url: instance)?.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        for link in [taira, minamoto, try XCTUnwrap(targeted.url)] {
            XCTAssertTrue(schemes.contains(try XCTUnwrap(link.scheme)))
            _ = try await NSWorkspace.shared.open([link], withApplicationAt: instance, configuration: .init())
            XCTAssertTrue(window.buttons["Cancel Pairing"].waitForExistence(timeout: 15))
            window.buttons["Cancel Pairing"].click()
        }
        XCTAssertTrue(window.buttons["Scan Screen…"].exists)
        XCTAssertTrue(window.buttons["Open Fearless Wallet"].exists)

        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(minamoto.absoluteString.utf8)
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
        let create = app.windows["main"].buttons.matching(NSPredicate(
            format: "label CONTAINS %@ OR title CONTAINS %@", "Create a New Wallet", "Create a New Wallet"
        )).firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 20), "The disposable profile must reach onboarding")
    }
}
