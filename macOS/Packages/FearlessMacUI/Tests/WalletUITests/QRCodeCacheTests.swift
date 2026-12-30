import CoreGraphics
import Foundation
import Testing
@testable import DesignSystem
@testable import WalletPreviewSupport
@testable import WalletUI

/// A QR code view is rebuilt whenever its parent's body runs (the asset
/// inspector on every balance update, the Receive sheet on Copy). Each
/// rebuild used to create a Core Image context and draw the code again:
/// about 12.7 ms on the main thread per rebuild. The suite stays on the main
/// actor so a lock in another suite cannot forget codes in the middle of a test.
@MainActor
@Suite("QR codes", .serialized)
struct QRCodeCacheTests {
    @Test func aRebuiltViewReusesTheCodeAlreadyDrawn() throws {
        QRCode.forgetDrawnCodes()
        let address = PreviewSampleData.alice.polkadot
        let first = try #require(QRCode.image(for: address))
        let second = try #require(QRCode.image(for: address))
        #expect(first === second, "the same payload is drawn once")
        #expect(QRCode.image(for: PreviewSampleData.evmAccount0) !== first)
    }

    @Test func eachSizeIsDrawnForItsOwnPixels() throws {
        QRCode.forgetDrawnCodes()
        let address = PreviewSampleData.alice.polkadot
        let small = try #require(QRCode.image(for: address, side: 184))
        let large = try #require(QRCode.image(for: address, side: 416))
        #expect(small.width == 184 && small.height == 184)
        #expect(large.width == 416 && large.height == 416)
        #expect(QRCode.image(for: address, side: 184) === small)
        #expect(QRCode.image(for: address, side: 0) == nil)
    }

    @Test func aKeptCodeIsTheSameImageAsAFreshOne() throws {
        let address = PreviewSampleData.alice.polkadot
        QRCode.forgetDrawnCodes()
        let kept = try #require(QRCode.image(for: address))
        QRCode.forgetDrawnCodes()
        let fresh = try #require(QRCode.image(for: address))
        #expect(kept !== fresh)
        #expect(kept.width == fresh.width && kept.height == fresh.height)
        #expect(pixels(kept) == pixels(fresh))
    }

    @Test func onlyRecentCodesAreKept() {
        QRCode.forgetDrawnCodes()
        for index in 0..<24 {
            _ = QRCode.image(for: "payload-\(index)")
        }
        #expect(QRCode.keptCodeCount == 16)
        #expect(QRCode.isKept("payload-23"))
        #expect(!QRCode.isKept("payload-7"), "the oldest codes go first")
        QRCode.forgetDrawnCodes()
        #expect(!QRCode.isKept("payload-23"))
    }

    @Test func lockingForgetsTheDrawnCodes() async {
        let app = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings())
        app.start(monitorSystem: false)
        #expect(await waitUntil { app.route == .main && app.selectedWallet != nil })
        _ = QRCode.image(for: PreviewSampleData.alice.polkadot)
        #expect(QRCode.isKept(PreviewSampleData.alice.polkadot))
        app.lock()
        #expect(!QRCode.isKept(PreviewSampleData.alice.polkadot))
    }

    private func pixels(_ image: CGImage) -> Data? {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return nil }
        return Data(bytes: data, count: image.width * image.height * 4)
    }
}
