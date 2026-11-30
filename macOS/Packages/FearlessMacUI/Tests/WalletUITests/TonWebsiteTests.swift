import CoreImage
import CoreImage.CIFilterBuiltins
import SolanaConnect
import Testing
import WalletPreviewSupport
@testable import WalletUI

@Suite("TON website pairing")
struct TonWebsiteTests {
    private func link(_ scheme: String = "tc", id: Character = "a") throws -> String {
        var url = try #require(URLComponents(string: scheme + "://"))
        let request = #"{"manifestUrl":"https://example.org/tonconnect-manifest.json","items":[{"name":"ton_addr"}]}"#
        url.queryItems = [.init(name: "v", value: "2"), .init(name: "id", value: String(repeating: id, count: 64)), .init(name: "r", value: request)]
        return try #require(url.string)
    }

    @Test @MainActor func browserLinksRouteToTheirProtocolAndWaitForUnlock() async throws {
        for input in [try link(), try link("fearless-tc"), "fearless://ton-connect?v=2"] {
            #expect(FearlessScenes.isTonLink(try #require(URL(string: input))))
        }
        #expect(!FearlessScenes.isTonLink(try #require(URL(string: "fearless://wc?uri=wc:abc"))))
        let model = TonWebsitesModel(services: PreviewWalletServices.make(), profile: "ton-test-" + UUID().uuidString)
        model.vaultChanged(.locked)
        await model.openFromBrowser(try #require(URL(string: link())))
        #expect(model.presentation == 1)
        #expect(model.proposal == nil && model.notice?.contains("Unlock") == true)
        await model.open("wc:other")
        #expect(model.failure != nil)
        model.vaultChanged(.uninitialized)
        #expect(model.notice == nil && model.sessions.isEmpty)
    }

    @Test func importedQRAndWindowPixelsSelectTheSameUnambiguousLink() throws {
        let uri = try link()
        #expect(try TonWebsitesModel.selectQR(["https://example.org", uri, uri]) == uri)
        #expect(throws: (any Error).self) { try TonWebsitesModel.selectQR([uri, try link(id: "b")]) }
        #expect(throws: (any Error).self) { try TonWebsitesModel.selectQR(["https://example.org"]) }
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(uri.utf8)
        let qr = try #require(generator.outputImage).transformed(by: .init(scaleX: 6, y: 6))
        let canvas = qr.composited(over: CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -24, dy: -24)))
        let context = CIContext()
        let image = try #require(context.createCGImage(canvas, from: canvas.extent))
        #expect(try WebsiteQRInput.read(image: image, selecting: TonWebsitesModel.selectQR) == uri)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try context.writePNGRepresentation(of: canvas, to: file, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        #expect(try WebsiteQRInput.read(file: file, selecting: TonWebsitesModel.selectQR) == uri)
    }
}
