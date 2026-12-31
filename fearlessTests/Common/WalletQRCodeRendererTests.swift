import CoreImage
import SSFQRService
import UIKit
import Vision
import XCTest
@testable import fearless

/// The branded QR code must scan at least as well as a plain one: these tests read the drawn picture back.
final class WalletQRCodeRendererTests: XCTestCase {
    private static let publicKey = Data(repeating: 0xBC, count: 32)
    private static let sora = "cnVkoGs3rEMqLqY27c2nfVXJRGdzNJk2ns78DcqtppaSRe8qm"
    private static let payloads = [
        "1BoatSLRHtKNngkdXEeobR76b53LETtpyT",
        "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4",
        "0x1234567890abcdef1234567890abcdef12345678",
        "EQDtFpEwcFAEcRe5mLVh2N6C0x-_hJEM7W61_JLnSF74p4q2",
        soraPayload(name: "fearlessgoogle", amount: ""),
        soraPayload(name: "財布: savings 🦅", amount: "123456.789012345678")
    ]

    private static func soraPayload(name: String, amount: String) -> String {
        let asset = "0x02000c" + String(repeating: "0", count: 58)
        return "substrate:\(sora):0x\(publicKey.map { String(format: "%02x", $0) }.joined()):\(name):\(asset):\(amount)"
    }

    private func draw(_ payload: String, points: CGFloat = 240) throws -> UIImage {
        try WalletQRCodeRenderer.brand.image(for: Data(payload.utf8), size: CGSize(width: points, height: points))
    }

    // MARK: - Scanning

    func testEveryPayloadReadsBackWithBothSystemScanners() throws {
        for payload in Self.payloads {
            let image = try XCTUnwrap(draw(payload).cgImage)
            XCTAssertEqual(detectorReads(image), [payload])
            XCTAssertEqual(try visionReads(image), [payload])
        }
    }

    /// A phone held away from the screen sees few, soft pixels for each module.
    func testCodesReadBackSmallAndBlurred() throws {
        for payload in Self.payloads {
            let quiet = WalletQRCodeRenderer.Layout.quietZone
            let modules = try WalletQRCodeMatrix(payload: Data(payload.utf8)).count + 2 * quiet
            let far = try photographed(XCTUnwrap(draw(payload).cgImage), side: modules * 4, blur: 1)
            XCTAssertEqual(try visionReads(far), [payload], "\(modules) modules at 4 px")
        }
    }

    func testServiceDrawsTheBrandedCodeAndReadsItsFieldsBack() async throws {
        let service = WalletQRService()
        let info = SoraQRInfo(
            prefix: "substrate", address: Self.sora, rawPublicKey: Self.publicKey,
            username: "fearlessgoogle", assetId: "0x02000c", amount: "12.5"
        )
        let size = CGSize(width: 240, height: 240)
        let image = try await service.generate(with: .addressInfo(info), qrSize: size)
        XCTAssertEqual(image.size, size)
        XCTAssertEqual(image.cgImage?.width, 720, "Sharp at three pixels per point")
        guard case let .qrInfo(.sora(read)) = try service.extractQrCode(from: image) else {
            return XCTFail("The branded code must decode")
        }
        XCTAssertEqual(read, info)
    }

    // MARK: - Drawing

    /// Reads the middle of every module: only the round clearing under the badge may differ from the plain code.
    func testEveryModuleKeepsItsPlaceOutsideTheRoundClearing() throws {
        for payload in Self.payloads {
            let matrix = try WalletQRCodeMatrix(payload: Data(payload.utf8))
            let pixels = try Pixels(XCTUnwrap(draw(payload).cgImage))
            let quiet = WalletQRCodeRenderer.Layout.quietZone
            let unit = CGFloat(pixels.side) / CGFloat(matrix.count + 2 * quiet)
            var cleared = 0
            for row in -quiet ..< matrix.count + quiet {
                for column in -quiet ..< matrix.count + quiet {
                    let inside = (0 ..< matrix.count).contains(row) && (0 ..< matrix.count).contains(column)
                    if inside, WalletQRCodeRenderer.isCleared(column, row, count: matrix.count) {
                        cleared += 1
                        continue
                    }
                    let middle = Self.middle(column, row, count: matrix.count)
                    let luminance = pixels.luminance(
                        left: (middle.x + CGFloat(quiet)) * unit, top: (middle.y + CGFloat(quiet)) * unit
                    )
                    if matrix.isDark(column, row) {
                        XCTAssertLessThan(luminance, 0.2, "module \(column),\(row)")
                    } else {
                        XCTAssertEqual(luminance, 1, accuracy: 0.001, "module \(column),\(row)")
                    }
                }
            }
            let share = Double(cleared) / Double(matrix.count * matrix.count)
            XCTAssertLessThan(share, 0.06, "Level M restores about 15 %; the badge must stay far below that")
        }
    }

    /// The rounded finder eyes cut into their four corner modules, so those are read a quarter module further in.
    private static func middle(_ column: Int, _ row: Int, count: Int) -> CGPoint {
        func inward(_ index: Int) -> CGFloat? {
            switch index {
            case 0, count - 7: return 0.25
            case 6, count - 1: return -0.25
            default: return nil
            }
        }
        let isEye = (column < 7 && row < 7) || (column >= count - 7 && row < 7) || (column < 7 && row >= count - 7)
        let center = CGPoint(x: CGFloat(column) + 0.5, y: CGFloat(row) + 0.5)
        guard isEye, let left = inward(column), let down = inward(row) else { return center }
        return CGPoint(x: center.x + left, y: center.y + down)
    }

    /// The old logo sat on a white rectangle more than twice as wide as itself.
    func testClearingIsRoundAndCentred() {
        for count in stride(from: 21, through: 97, by: 4) {
            let row = count / 2
            let across = (0 ..< count).filter { WalletQRCodeRenderer.isCleared($0, row, count: count) }
            let down = (0 ..< count).filter { WalletQRCodeRenderer.isCleared(row, $0, count: count) }
            XCTAssertEqual(across, down)
            XCTAssertEqual(across.first, across.last.map { count - 1 - $0 })
            if let edge = across.first, across.count >= 7 {
                XCTAssertFalse(WalletQRCodeRenderer.isCleared(edge, edge, count: count), "No square corners")
            }
        }
    }

    func testEveryGlowColourIsDarkOnTheField() {
        for stop in WalletQRCodeRenderer.brand.glow {
            let luminance = Pixels.luminance(UIColor(cgColor: stop.color))
            XCTAssertGreaterThanOrEqual(1.05 / (luminance + 0.05), 4.5, "\(stop.color)")
        }
    }

    @MainActor
    func testNothingCoversTheCodeInTheReceiveScreen() throws {
        let view = QRView(frame: CGRect(x: 0, y: 0, width: 240, height: 240))
        view.qrImageView.image = try draw(Self.payloads[4])
        view.layoutIfNeeded()
        let field = try XCTUnwrap(view.qrImageView.superview)
        XCTAssertEqual(field.subviews, [view.qrImageView])
        XCTAssertTrue(field.clipsToBounds)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds, format: format)
        let screen = renderer.image { view.layer.render(in: $0.cgContext) }
        XCTAssertEqual(try visionReads(XCTUnwrap(screen.cgImage)), [Self.payloads[4]])
        let attachment = XCTAttachment(image: screen)
        attachment.name = "receive-qr-branded"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Helpers

    private func detectorReads(_ image: CGImage) -> [String] {
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let features = detector?.features(in: CIImage(cgImage: image)) ?? []
        return features.compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    private func visionReads(_ image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        #if targetEnvironment(simulator)
            // The simulator cannot run the newer revisions' model: they find no code at all, not even a plain one.
            // Revision 2 works there on the CPU only.
            request.revision = VNDetectBarcodesRequestRevision2
            request.usesCPUOnly = true
        #endif
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }

    private func photographed(_ image: CGImage, side: Int, blur: Double) throws -> CGImage {
        let scale = CGFloat(side) / CGFloat(image.width)
        let small = CIImage(cgImage: image).clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": scale])
            .applyingGaussianBlur(sigma: blur)
        return try XCTUnwrap(CIContext().createCGImage(small, from: CGRect(x: 0, y: 0, width: side, height: side)))
    }

    private struct Pixels {
        let side: Int
        private let bytes: [UInt8]

        init(_ image: CGImage) throws {
            side = image.width
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                )
                try XCTUnwrap(context).draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            self.bytes = bytes
        }

        func luminance(left: CGFloat, top: CGFloat) -> CGFloat {
            let start = (Int(top) * side + Int(left)) * 4
            return Self.luminance((0 ..< 3).map { CGFloat(bytes[start + $0]) / 255 })
        }

        static func luminance(_ color: UIColor) -> CGFloat {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            return luminance([red, green, blue])
        }

        /// WCAG relative luminance.
        private static func luminance(_ channels: [CGFloat]) -> CGFloat {
            let linear = channels.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
    }
}
