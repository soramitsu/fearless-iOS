import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
@preconcurrency import ScreenCaptureKit
import IrohaConnect
import WalletPreviewSupport
import WebsiteQR
import XCTest
@testable import WalletUI

final class IrohaWebsiteQRTests: XCTestCase {
    private let walletURI = "irohaconnect://connect?" +
        "sid=yjnfVXnZeSYGYZRtmaP7falZC6w04-qu9eQ-9dBsDvQ&" +
        "network_id=hash%3A82531CE8EAE8BFF6BEECA4698BFD13A3BC8BEC5F0EE0D23D428C97FC17AB0F3B%233E94&" +
        "app_pk=ew1H2TQn-DERYHgcfHM_2J-IlwrvSQ2KoO4ZpMuKGxQ&" +
        "nonce=EREREREREREREREREREREQ&v=1&role=wallet&" +
        "node=https%3A%2F%2Ftaira.sora.org&" +
        "token=IiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI&" +
        "relay=REREREREREREREREREREREREREREREREREREREREREQ"

    func testSelectOnlyOneIrohaWalletHandoff() throws {
        let select = IrohaPairingInput.selectQR
        let canonical = walletURI.replacingOccurrences(of: "irohaconnect:", with: "iroha:")
        XCTAssertEqual(try select(["https://example.org", canonical]), canonical)
        XCTAssertEqual(try select([walletURI, walletURI]), walletURI)
        XCTAssertEqual(try select(["iroha://pay?amount=1", canonical, walletURI]), canonical)
        let targeted = walletURI.replacingOccurrences(of: "irohaconnect:", with: "fearless:")
        XCTAssertEqual(try select([targeted, walletURI]), targeted)
        XCTAssertThrowsError(try select([]))
        XCTAssertThrowsError(try select(["https://example.org"]))
        XCTAssertThrowsError(try select([walletURI, canonical.replacingOccurrences(of: "IiIiIi", with: "JiIiIi")]))
        XCTAssertThrowsError(try select([walletURI.replacingOccurrences(of: "role=wallet", with: "role=app")]))
    }

    @MainActor
    func testBrowserLinkWaitsForFirstWalletDuringSetup() async {
        for scenario: PreviewScenario in [.firstRun, .emptyWalletList] {
            let services = PreviewWalletServices.make(scenario: scenario)
            let pairing = IrohaConnectModel(services: services)
            let app = AppModel(services: services, settings: makeSettings(), iroha: pairing)
            await pairing.open(walletURI)
            if scenario.vault == .uninitialized { await app.handle(.uninitialized) }
            await app.handle(.unlocked)
            XCTAssertTrue(pairing.hasPendingLink)
            XCTAssertEqual(pairing.phase, .idle)
            XCTAssertNil(pairing.failure)
        }
    }

    @MainActor
    func testImportAndWindowCaptureReadAFullLengthPairingCode() async throws {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(walletURI.utf8)
        let qr = try XCTUnwrap(generator.outputImage).transformed(by: .init(scaleX: 6, y: 6))
        let canvas = qr.composited(over: CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -24, dy: -24)))
        let context = CIContext()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try context.writePNGRepresentation(of: canvas, to: file, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        XCTAssertEqual(try IrohaPairingInput.selectQR(WebsiteQRCode.payloads(file: file)), walletURI)

        guard #available(macOS 14.4, *), NSScreen.main != nil else { throw XCTSkip("Window capture requires WindowServer and macOS 14.4.") }
        _ = NSApplication.shared
        let image = try XCTUnwrap(context.createCGImage(canvas, from: canvas.extent))
        let frame = NSRect(origin: .zero, size: canvas.extent.size)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSImageView(frame: frame)
        view.image = NSImage(cgImage: image, size: frame.size)
        window.contentView = view
        window.orderBack(nil)
        window.display()
        defer { window.close() }
        let content = try await SCShareableContent.currentProcess
        let source = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
        let filter = SCContentFilter(desktopIndependentWindow: source)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        config.showsCursor = false
        let captured = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        XCTAssertEqual(try IrohaPairingInput.selectQR(WebsiteQRCode.payloads(in: captured)), walletURI)
    }
}
