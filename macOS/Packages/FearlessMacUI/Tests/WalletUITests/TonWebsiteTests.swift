import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import WebsiteQR
import Testing
import WalletPreviewSupport
@testable import WalletUI

extension CovM2 {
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

        @Test @MainActor func coldBrowserHandoffKeepsInvalidRequestFeedbackDuringStartup() async throws {
            let pairing = TonWebsitesModel(services: PreviewWalletServices.make(scenario: .firstRun), profile: "ton-test-" + UUID().uuidString)
            await pairing.openFromBrowser(try #require(URL(string: "fearless-tc://?v=1")))
            pairing.vaultChanged(.uninitialized)
            #expect(pairing.failure?.contains("TON Connect v2") == true)
        }

        @Test @MainActor func sdkSessionReturnAndTransactionAmounts() async throws {
            let model = TonWebsitesModel(services: PreviewWalletServices.make(scenario: .firstRun), profile: "ton-test-" + UUID().uuidString)
            let url = try #require(URL(string: "fearless-tc://?id=" + String(repeating: "a", count: 64) + "&ret=none"))
            await model.openFromBrowser(url)
            #expect(model.failure == nil && model.pending == nil && model.presentation == 1)
            #expect(TonWebsitesView.tonAmount("10000001") == "0.010000001 TON")
            #expect(TonWebsitesView.tonAmount("1000000000") == "1 TON")
            #expect(TonWebsitesView.tonAmount("0") == "0 TON")
        }

        @Test @MainActor func browserPairingWaitsForAnAccountDuringSetup() async throws {
            for scenario: PreviewScenario in [.firstRun, .emptyWalletList] {
                let services = PreviewWalletServices.make(scenario: scenario)
                let pairing = TonWebsitesModel(services: services, profile: "ton-test-" + UUID().uuidString)
                let app = AppModel(services: services, settings: makeSettings(), tonWebsites: pairing)
                await pairing.openFromBrowser(try #require(URL(string: link())))
                if scenario.vault == .uninitialized { await app.handle(.uninitialized) }
                await app.handle(.unlocked)
                #expect(pairing.pending?.clientID == String(repeating: "a", count: 64))
                #expect(pairing.proposal == nil && pairing.sessions.isEmpty)
            }
        }

        @Test @MainActor func importedQRAndWindowPixelsSelectTheSameUnambiguousLink() async throws {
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
            #expect(try TonWebsitesModel.selectQR(WebsiteQRCode.payloads(in: image)) == uri)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            try context.writePNGRepresentation(of: canvas, to: file, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            #expect(try TonWebsitesModel.selectQR(WebsiteQRCode.payloads(file: file)) == uri)

            guard #available(macOS 14.4, *), NSScreen.main != nil else { return }
            _ = NSApplication.shared
            let frame = NSRect(origin: .zero, size: canvas.extent.size)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let view = NSImageView(frame: frame)
            view.image = NSImage(cgImage: image, size: frame.size)
            window.contentView = view
            window.orderBack(nil)
            window.display()
            let capture = try await TestWindowCapture.image(of: window)
            #expect(try TonWebsitesModel.selectQR(WebsiteQRCode.payloads(in: capture)) == uri)
        }
    }
}
