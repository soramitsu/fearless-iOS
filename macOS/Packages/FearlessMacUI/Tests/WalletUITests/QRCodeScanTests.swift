import CoreGraphics
import CoreImage
import Foundation
import SwiftUI
import Testing
import WebsiteQR
@testable import DesignSystem
@testable import WalletPreviewSupport

/// The branded code must read as well as a plain one. These tests read back
/// what the window shows, at the two sizes the app uses.
extension CovM3UI {
    @MainActor
    @Suite("QR code scanning")
    struct QRCodeScanTests {
        private static let sora = "cnVkoGs3rEMqLqY27c2nfVXJRGdzNJk2ns78DcqtppaSRe8qm"
        private static let payloads = [
            "1BoatSLRHtKNngkdXEeobR76b53LETtpyT",
            "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4",
            "0x1234567890abcdef1234567890abcdef12345678",
            "EQDtFpEwcFAEcRe5mLVh2N6C0x-_hJEM7W61_JLnSF74p4q2",
            sora
        ]

        @Test(arguments: [CGFloat(240), 104], [CGFloat(1), 2])
        func bothSystemScannersReadTheCodeOnScreen(points: CGFloat, scale: CGFloat) async throws {
            for payload in Self.payloads {
                await Task.yield()
                let renderer = ImageRenderer(content: QRCodeView(payload).frame(width: points, height: points))
                renderer.scale = scale
                let screen = try #require(renderer.cgImage)
                #expect(screen.width == Int(points * scale))
                #expect(try WebsiteQRCode.payloads(in: screen) == [payload], "Vision, \(points) pt at \(scale)x")
                // A 104-point code on a standard display has two pixels per module, too few for the older scanner.
                if points * scale > 104 {
                    #expect(detectorReads(screen) == [payload], "Core Image, \(points) pt at \(scale)x")
                }
            }
        }

        @Test func theBadgeSitsInARoundClearingInTheBrandColours() async throws {
            let code = try #require(await CovM3Render.pixels(QRCodeView(Self.sora), size: CGSize(width: 240, height: 240), scale: 2))
            let modules = try WalletQRCodeMatrix(payload: Data(Self.sora.utf8)).count
            let unit = 480 / CGFloat(modules + 2 * WalletQRCodeRenderer.Layout.quietZone)
            let clearing = CGFloat(modules) * WalletQRCodeRenderer.Layout.badgeDiameter / 2 + WalletQRCodeRenderer.Layout.badgeGap
            // White all the way round the badge, just inside the clearing's edge.
            for degrees in stride(from: 0.0, to: 360, by: 15) {
                let angle = degrees * .pi / 180
                let distance = (clearing - 0.25) * unit
                let pixel = code.at(Int(240 + distance * cos(angle)), Int(240 + distance * sin(angle)))
                #expect(pixel.r > 235 && pixel.g > 235 && pixel.b > 235, "\(degrees)°")
            }
            #expect(code.near(0xD6006A, tolerance: 24) > 1_000, "pink around the badge")
            #expect(code.near(0x120A2E, tolerance: 24, in: CGRect(x: 0, y: 0, width: 480, height: 480)) > 200, "ink at the corners")
        }

        private func detectorReads(_ image: CGImage) -> [String] {
            let detector = CIDetector(
                ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
            )
            return (detector?.features(in: CIImage(cgImage: image)) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        }
    }
}
