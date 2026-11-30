import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers
import XCTest
@testable import SolanaConnect

final class PairingInputTests: XCTestCase {
    let topic = String(repeating: "a", count: 64)
    var uri: String { "wc:\(topic)@2?relay-protocol=irn&symKey=" + String(repeating: "b", count: 64) }

    func testBrowserAndPastedPairingLinks() throws {
        let encoded = try XCTUnwrap(uri.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        for input in [uri, "fearless://wc?uri=" + uri, "fearless://wc?uri=" + encoded, "  " + uri + "\n"] {
            XCTAssertEqual(try PairingInput.link(input), uri)
        }
        for input in ["wc:\(topic)@2", "fearless://", "fearless://wc", "fearless://wc?uri=wc:\(topic)@2"] {
            XCTAssertNil(try PairingInput.link(input))
        }
        for input in [uri + "&expiryTimestamp=1", uri + "#broken", uri + "%xx", "https://example.org", "wc:\(topic)@1", "fearless://other", String(repeating: "a", count: 8193)] {
            XCTAssertThrowsError(try PairingInput.link(input))
        }
    }

    @MainActor
    func testCaptureReadsPairingCodeFromARealMacWindow() async throws {
        guard #available(macOS 14.4, *), NSScreen.main != nil else { throw XCTSkip("Requires a macOS WindowServer and the current-process capture API") }
        _ = NSApplication.shared
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(uri.utf8)
        let qr = try XCTUnwrap(generator.outputImage).transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        let canvas = qr.composited(over: CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -24, dy: -24)))
        let pixels = try XCTUnwrap(CIContext().createCGImage(canvas, from: canvas.extent))
        let frame = NSRect(origin: .zero, size: canvas.extent.size)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSImageView(frame: frame)
        view.image = NSImage(cgImage: pixels, size: frame.size)
        window.contentView = view
        window.orderBack(nil)
        window.display()
        defer { window.close() }
        // Resolve only this test process's synthetic QR window, including when it is occluded.
        let content = try await SCShareableContent.currentProcess
        let source = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
        let filter = SCContentFilter(desktopIndependentWindow: source)
        let value = try await PairingInput.qr(from: filter)
        XCTAssertEqual(value, uri)
    }

    func testScreenWithTwoDifferentPairingCodesRequiresChoosingOne() throws {
        func symbol(_ text: String) throws -> CIImage {
            let generator = CIFilter.qrCodeGenerator()
            generator.message = Data(text.utf8)
            return try XCTUnwrap(generator.outputImage).transformed(by: .init(scaleX: 6, y: 6))
        }
        let left = try symbol(uri)
        let right = try symbol(uri.replacingOccurrences(of: topic, with: String(repeating: "c", count: 64)))
            .transformed(by: .init(translationX: left.extent.width + 90, y: 0))
        let background = CIImage(color: .white).cropped(to: left.extent.union(right.extent).insetBy(dx: -36, dy: -36))
        let screen = left.composited(over: right.composited(over: background))
        let pixels = try XCTUnwrap(CIContext().createCGImage(screen, from: screen.extent))
        XCTAssertThrowsError(try PairingInput.qr(in: pixels)) { error in
            XCTAssertEqual(error as? PairingInputError, .multiple)
        }
    }

    func testDesktopPixelsAndImportedImageUseTheSameWalletConnectQR() throws {
        let generator = CIFilter.qrCodeGenerator()
        let context = CIContext()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        for value in [uri, "https://example.org"] {
            generator.message = Data(value.utf8)
            let qr = try XCTUnwrap(generator.outputImage).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
            let canvas = qr.composited(over: CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -32, dy: -32)))
            let image = try XCTUnwrap(context.createCGImage(canvas, from: canvas.extent))
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            if value == uri {
                XCTAssertEqual(try PairingInput.qr(in: image), uri)
                XCTAssertEqual(try PairingInput.qr(file: file), uri)
            } else { XCTAssertThrowsError(try PairingInput.qr(file: file)) }
        }
    }
}
