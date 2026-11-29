import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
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
        for input in ["wc:\(topic)@2", "fearless://wc", "fearless://wc?uri=wc:\(topic)@2"] {
            XCTAssertNil(try PairingInput.link(input))
        }
        for input in [uri + "&expiryTimestamp=1", uri + "#broken", uri + "%xx", "https://example.org", "wc:\(topic)@1", "fearless://other", String(repeating: "a", count: 8193)] {
            XCTAssertThrowsError(try PairingInput.link(input))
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
