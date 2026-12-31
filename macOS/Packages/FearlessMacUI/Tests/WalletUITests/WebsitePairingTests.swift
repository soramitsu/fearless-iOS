import AppKit
import Foundation
import Testing
import WalletPreviewSupport
@testable import SolanaConnect
@testable import WalletUI

extension CovM2 {
    @Suite("Website pairing inputs")
    struct WebsitePairingTests {
        private let pairingURI = "wc:" + String(repeating: "a", count: 64) + "@2?relay-protocol=irn&symKey=" + String(
            repeating: "b",
            count: 64
        )

        private func ton(_ base: String = "tc://") throws -> String {
            var parts = try #require(URLComponents(string: base))
            parts.queryItems = [
                .init(name: "v", value: "2"),
                .init(name: "id", value: String(repeating: "a", count: 64)),
                .init(
                    name: "r",
                    value: #"{"manifestUrl":"https://example.org/manifest.json","items":[{"name":"ton_addr"}]}"#
                )
            ]
            return try #require(parts.string)
        }

        @Test func recognisesPairingLinksAndWrappedWalletURLs() throws {
            let escaped = try #require(pairingURI.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
            let wrapped = "fearless://wc?uri=" + escaped
            #expect(try WebsitePairing.parse("  " + wrapped + "\n") == WebsitePairing(
                service: .walletConnect,
                link: pairingURI
            ))
            #expect(try WebsitePairing.selectQR([pairingURI, wrapped, "https://example.org"]).link == pairingURI)
            for scheme in [
                "tc://",
                "fearless-tc://",
                "fearless://ton-connect",
                "https://fearlesswallet.io/ton-connect/mac"
            ] {
                let link = try ton(scheme)
                #expect(try WebsitePairing.parse(link) == WebsitePairing(service: .ton, link: link))
                #expect(try WebsitePairing.selectQR([link, link]).service == .ton)
            }
        }

        @Test func rejectsAmbiguousImagesInvalidLinksAndExpiredCodes() throws {
            let tonLink = try ton()
            for image in [[pairingURI, tonLink], [tonLink, pairingURI]] {
                #expect(throws: WebsitePairing.InputError.multiple) { try WebsitePairing.selectQR(image) }
            }
            let second = pairingURI.replacingOccurrences(of: "aaaa", with: "cccc")
            #expect(throws: (any Error).self) { try WebsitePairing.selectQR([pairingURI, second, tonLink]) }
            #expect(throws: (any Error).self) { try WebsitePairing.selectQR([pairingURI, second]) }
            #expect(throws: WebsitePairing.InputError.missing) {
                try WebsitePairing.selectQR(["https://example.org"])
            }
            let expired = pairingURI + "&expiryTimestamp=1"
            #expect(throws: PairingInputError.expired) { try WebsitePairing.selectQR([expired]) }
            for invalid in [
                "",
                "https://example.org",
                "wc:invalid",
                "tc://?v=1",
                "fearless://connect",
                "fearless://wc",
                "iroha://connect?sid=invalid",
                String(repeating: "x", count: 65537)
            ] {
                #expect(throws: (any Error).self) { try WebsitePairing.parse(invalid) }
            }
        }

        @Test @MainActor func routesOnlyToTheMatchingServiceWhileLocked() async throws {
            let services = PreviewWalletServices.make()
            let relay = WebsiteTestTransport()
            let model = SolanaConnectModel(services: services, transport: relay)
            let websites = TonWebsitesModel(services: services, profile: UUID().uuidString)
            let app = AppModel(
                services: services,
                settings: makeSettings(),
                connections: model,
                tonWebsites: websites
            )
            await model.vaultChanged(.locked)
            websites.vaultChanged(.locked)
            try await WebsitePairing.parse(pairingURI).open(in: app)
            #expect(websites.pending == nil && model.notice != nil && relay.pairings.isEmpty)
            try await WebsitePairing.parse(ton()).open(in: app)
            #expect(websites.pending != nil && websites.proposal == nil)
            #expect(app.websiteReviews.isEmpty)
            await model.vaultChanged(.unlocked)
            #expect(relay.pairings == [pairingURI])
            let unavailable = AppModel(services: services, settings: makeSettings())
            #expect(unavailable.websiteServices.isEmpty)
            await #expect(throws: WebsitePairing.InputError.unavailable) {
                try await WebsitePairing.parse(pairingURI).open(in: unavailable)
            }
        }

        @Test @MainActor func pasteButtonReadsOnlyOnPressAndRecoversFromBadInput() async throws {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let services = PreviewWalletServices.make()
            let relay = WebsiteTestTransport()
            let model = SolanaConnectModel(services: services, transport: relay)
            await model.vaultChanged(.unlocked)
            let app = AppModel(services: services, settings: makeSettings(), connections: model)
            board.setString(pairingURI, forType: .string)
            let host = CovM2Host(
                WebsitePairingForm(app: app, pasteboard: board), size: CGSize(width: 460, height: 420)
            )
            defer { host.close() }
            await host.settle()
            #expect(relay.pairings.isEmpty)
            board.clearContents()
            board.setString("https://example.org", forType: .string)
            try #require(await host.press("Paste Link"))
            try #require(await host.waitFor { $0.hasFragment("Copy the pairing link") })
            #expect(relay.pairings.isEmpty)
            board.clearContents()
            board.setString(pairingURI, forType: .string)
            try #require(await host.press("Paste Link"))
            // The form clears its previous error before the asynchronous relay call finishes.
            try #require(await host.waitFor { !relay.pairings.isEmpty && !$0.hasFragment("Copy the pairing link") })
            #expect(relay.pairings == [pairingURI])
            #expect(!host.tree.hasFragment(pairingURI))
        }

        @Test @MainActor func displaysOnlyTheWebsiteHostAndPort() {
            #expect(ConnectedWebsites
                .siteName("https://name@swap.example.org:8443/path?q=1") == "swap.example.org:8443")
            #expect(ConnectedWebsites.siteName("https://example.org") == "example.org")
            #expect(ConnectedWebsites.siteName("no host") == "Unknown website")
        }
    }
}
