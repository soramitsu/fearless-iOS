import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import IrohaConnect
import WalletPreviewSupport
import WebsiteQR
import XCTest
@testable import WalletUI

final class IrohaWebsiteQRTests: XCTestCase {
    @MainActor
    func testCaptureRejectsMissingWindowGeometryAndScalesLargeWindows() throws {
        for invalid in [CGSize.zero, CGSize(width: CGFloat.infinity, height: 20), CGSize(width: 20, height: CGFloat.nan)] {
            XCTAssertThrowsError(try WebsiteQRScanner.captureDimensions(size: invalid, pixelScale: 2))
        }
        let size = try WebsiteQRScanner.captureDimensions(size: CGSize(width: 4096, height: 2048), pixelScale: 2)
        XCTAssertEqual(size.width, 4096)
        XCTAssertEqual(size.height, 2048)
    }

    private let walletURI = "irohaconnect://connect?" +
        "sid=kyHxW9CQDbITIuKDCD-acERtuu_2dgidKXKil0kKmv0&" +
        "network_id=hash%3A92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3%23FE85&" +
        "app_pk=ew1H2TQn-DERYHgcfHM_2J-IlwrvSQ2KoO4ZpMuKGxQ&" +
        "nonce=EREREREREREREREREREREQ&v=1&role=wallet&" +
        "node=https%3A%2F%2Fminamoto.sora.org&" +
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
        let captured = try await TestWindowCapture.image(of: window)
        XCTAssertEqual(try IrohaPairingInput.selectQR(WebsiteQRCode.payloads(in: captured)), walletURI)
    }
}
