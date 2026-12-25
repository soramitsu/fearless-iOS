import AppKit
import DesignSystem
import FearlessWalletConnect
import SwiftUI
import Testing
import WalletCore
import WalletPreviewSupport
@testable import IrohaConnect
@testable import SolanaConnect
@testable import TonConnect
@testable import WalletUI

extension CovM2 {
    @MainActor
    @Suite("Website connections")
    struct WebsiteGalleryTests {
        private func unlockedApp(relay: WebsiteTestTransport, iroha: IrohaConnectModel? = nil) async -> AppModel {
            let base = PreviewWalletServices.make(scenario: .standard.instant())
            let services = WalletServices(
                vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                balances: base.balances, prices: base.prices, transfers: base.transfers,
                activity: base.activity, evmDApps: ExampleEVMSigner()
            )
            let model = SolanaConnectModel(services: services, transport: relay)
            let app = AppModel(
                services: services, settings: makeSettings(), clipboard: CovM1Make.clipboard().0,
                connections: model, iroha: iroha ?? IrohaConnectModel(services: services),
                tonWebsites: TonWebsitesModel(services: services, profile: UUID().uuidString)
            )
            await model.vaultChanged(.unlocked)
            await app.handle(.unlocked)
            BrandFont.registerIfNeeded()
            return app
        }

        private func proposal(id: Int64, domain: String, verified: Bool = true) throws -> WalletConnectClient.Event {
            let peer = AppMetadata(name: "Example Swap", description: "", url: "https://" + domain, icons: [])
            let chain = try #require(Blockchain("eip155:1"))
            let proposal = Session.Proposal(
                id: id, pairingTopic: "test-\(id)", proposer: peer,
                requiredNamespaces: ["eip155": .init(chains: [chain], methods: ["personal_sign"], events: [])],
                optionalNamespaces: nil, sessionProperties: nil, expiryDate: .distantFuture
            )
            let verification = VerifyContext(
                origin: peer.url,
                validation: verified ? .valid : .unknown,
                verifyUrl: ""
            )
            return .sessionProposal(proposal, verification)
        }

        /// Drive the real screen with in-memory wallets and a local relay.
        @Test func pairingReviewAndConnectedWebsite() async throws {
            let relay = WebsiteTestTransport()
            let app = await unlockedApp(relay: relay)
            let model = try #require(app.connections)
            let domain = "swap.example.org"
            let view = WebsiteConnectionsView(app: app).environment(\.staticRendering, true)
            let host = CovM2Host(view, size: CGSize(width: 590, height: 530))
            defer { host.close() }

            await host.settle()
            #expect(app.websiteServices == [.walletConnect, .ton, .iroha])
            #expect(!app.showsIrohaSakura(reviewing: nil))
            #expect(app.websiteSessionCount == 0)
            for service in app.websiteServices {
                #expect(host.tree.hasFragment(service.rawValue))
            }
            #expect(host.tree.button("Scan Screen")?.enabled == true)
            #expect(host.tree.button("Open QR Image")?.enabled == true)
            #expect(host.tree.button("Paste Link")?.enabled == true)
            try await Self.capture(view, state: "pairing")

            await model.open("invalid link")
            try #require(await host.press("Dismiss"))
            #expect(model.failure == nil)

            try relay.onEvent?(proposal(id: 1, domain: domain))
            #expect(app.websiteReviews == [.walletConnect])
            try #require(await host.waitFor { $0.button("Allow Connection")?.enabled == true })
            #expect(host.tree.button("Decline")?.enabled == true)
            #expect(host.tree.button("Scan Screen") == nil)
            try await Self.capture(view, state: "review")

            try #require(await host.press("Allow Connection"))
            try #require(await host.waitFor { $0.button("Disconnect")?.enabled == true })
            #expect(app.websiteReviews.isEmpty)
            #expect(app.websiteSessionCount == 1)
            #expect(host.tree.button("Allow Connection") == nil)
            try await Self.capture(view, state: "connected")

            try await checkSignatureDecline(in: host, view: view, relay: relay)

            await app.handle(.locked)
            await host.settle()
            #expect(app.websiteSessionCount == 0)
            #expect(host.tree.button("Open Fearless Wallet")?.enabled == true)
            #expect(host.tree.button("Disconnect") == nil)
            #expect(!host.tree.hasFragment(domain))
            try await Self.capture(view, state: "locked")

            await app.handle(.unlocked)
            try #require(await host.press("Disconnect"))
            #expect(relay.sessions.isEmpty)
            #expect(app.websiteSessionCount == 0)
            #expect(host.tree.button("Disconnect") == nil)
            #expect(model.notice == "Website disconnected.")
        }

        private func checkSignatureDecline(
            in host: CovM2Host, view: some View, relay: WebsiteTestTransport
        ) async throws {
            let session = try #require(relay.sessions.first)
            let account = try #require(session.accounts.first)
            let request = Request(
                id: 27, topic: session.topic, method: "personal_sign",
                params: AnyCodable(["0x4869", account.address]), chainId: account.blockchain
            )
            let verified = VerifyContext(origin: session.peer.url, validation: .valid, verifyUrl: "")
            relay.onEvent?(.sessionRequest(request, verified))
            try #require(await host.waitFor { $0.hasFragment("App password") })
            #expect(host.tree.has("Hi"))
            #expect(host.tree.button("Sign")?.enabled == false)
            #expect(relay.answers.isEmpty)
            try await Self.capture(view, state: "signature")
            try #require(await host.press("Decline"))
            #expect(relay.answers.count == 1)
        }

        @Test func queuedRequestsNeedSeparateDecisionsAtCompactWidth() async throws {
            let relay = WebsiteTestTransport()
            let app = await unlockedApp(relay: relay)
            let view = WebsiteConnectionsView(app: app).environment(\.staticRendering, true)
            let host = CovM2Host(view, size: CGSize(width: 460, height: 420))
            defer { host.close() }
            try relay.onEvent?(proposal(id: 1, domain: "first.example.org", verified: false))
            try relay.onEvent?(proposal(id: 2, domain: "next.example.org"))
            try #require(await host.waitFor { $0.button("Decline")?.enabled == true })
            #expect(app.websiteReviews.count == 2)
            #expect(host.tree.hasFragment("unverified"))
            try await Self.capture(view, state: "queued")
            try #require(await host.press("Decline"))
            #expect(app.websiteReviews == [.walletConnect])
            #expect(!host.tree.hasFragment("unverified"))
            try #require(await host.press("Decline"))
            #expect(relay.refusals.count == 2)
            #expect(app.websiteReviews.isEmpty)
            #expect(relay.sessions.isEmpty)
        }

        @Test func tonProofShowsMainnetAddressAndRequiresApproval() async throws {
            let base = PreviewWalletServices.make(scenario: .standard.instant())
            let services = WalletServices(
                vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                balances: base.balances, prices: base.prices, transfers: base.transfers,
                activity: base.activity, tonAccounts: PreviewTonAccounts()
            )
            let app = AppModel(services: services, settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            await app.handle(.unlocked)
            BrandFont.registerIfNeeded()
            let model = TonWebsitesModel(services: services, profile: UUID().uuidString)
            let request = try TonConnectRequest(
                clientID: String(repeating: "a", count: 64),
                manifestURL: #require(URL(string: "https://example.org/manifest.json")),
                requestedNetwork: nil, proofPayload: "example-nonce", unsupportedItems: [], traceID: nil
            )
            let data = Data(#"{"url":"https://example.org","name":"Example"}"#.utf8)
            let proposal = try TonConnectProposal(request: request, data: data, generation: UUID())
            let view = ScrollView {
                TonConnectionReview(app: app, model: model, proposal: proposal)
                    .frame(maxWidth: 680, alignment: .leading).padding(20)
            }.environment(\.staticRendering, true)
            let host = CovM2Host(view, size: CGSize(width: 590, height: 530))
            defer { host.close() }
            try #require(await host.waitFor { $0.hasFragment("signed proof") && $0.hasFragment("App password") })
            #expect(model.network == .mainnet)
            #expect(host.tree.button("Copy Address")?.enabled == true)
            #expect(host.tree.hasFragment(PreviewTonAccounts.address))
            #expect(host.tree.button("Sign In and Connect")?.enabled == false)
            #expect(host.tree.button("Decline")?.enabled == true)
            try await Self.capture(view, state: "ton")
        }

        @Test func incomingWalletConnectRequestKeepsIrohaReviewOnScreen() async throws {
            // Reuse the Connect package's recorded browser handoff without contacting the relay.
            let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../../FearlessMacConnect/Tests/IrohaConnectTests/Fixtures/browser.json")
            let fixture = try JSONDecoder().decode(BrowserHandoff.self, from: Data(contentsOf: file))
            let socket = ReviewSocket()
            socket.frames.continuation.yield(fixture.open)
            let iroha = IrohaConnectModel(
                signer: fixture, verifyNetwork: { _, _ in }, socketFactory: { _ in socket }
            )
            defer { iroha.disconnect() }
            let relay = WebsiteTestTransport()
            let app = await unlockedApp(relay: relay, iroha: iroha)
            let view = WebsiteConnectionsView(app: app).environment(\.staticRendering, true)
            let host = CovM2Host(view, size: CGSize(width: 590, height: 530))
            defer { host.close() }
            await app.handle(.locked)
            try await WebsitePairing.selectQR([fixture.walletURI]).open(in: app)
            #expect(iroha.hasPendingLink)
            #expect(app.showsIrohaSakura(reviewing: nil))
            try await Self.capture(view, state: "iroha-pending")
            await app.handle(.unlocked)
            try #require(await host.waitFor { $0.button("Decline")?.enabled == true })
            #expect(app.websiteReviews == [.iroha])
            #expect(app.showsIrohaSakura(reviewing: .iroha))
            #expect(!app.showsIrohaSakura(reviewing: .ton))
            #expect(!app.showsIrohaSakura(reviewing: .walletConnect))
            #expect(await host.waitFor { $0.hasFragment("App password") })
            #expect(host.tree.button("Allow Connection")?.enabled == false)
            try await Self.capture(view, state: "iroha")

            try relay.onEvent?(proposal(id: 3, domain: "next.example.org"))
            await host.settle()
            #expect(app.websiteReviews.count == 2)
            #expect(host.tree.hasFragment("Iroha Connect"))
            try #require(await host.press("Decline"))
            #expect(iroha.phase == .idle)
            #expect(relay.refusals.isEmpty)
            #expect(app.websiteReviews == [.walletConnect])
            try #require(await host.press("Decline"))
            #expect(relay.refusals.count == 1)
        }

        /// Set FEARLESS_CONNECT_PREVIEWS to a directory to inspect each size in both appearances.
        static func capture(_ view: some View, state: String, height: CGFloat? = nil) async throws {
            guard let path = ProcessInfo.processInfo.environment["FEARLESS_CONNECT_PREVIEWS"] else { return }
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let sizes = [
                CGSize(width: 460, height: 420),
                CGSize(width: 590, height: 530),
                CGSize(width: 760, height: 680)
            ]
            for size in sizes.map({ CGSize(width: $0.width, height: height ?? $0.height) }) {
                for scheme in [ColorScheme.light, .dark] {
                    let content = view
                        .background(Color(nsColor: .windowBackgroundColor))
                        .environment(\.colorScheme, scheme)
                        .environment(\.appearsActive, true)
                    let host = CovM2Host(content, size: size)
                    defer { host.close() }
                    host.window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
                    await host.settle()
                    let rect = host.hosting.bounds
                    let bitmap = try #require(host.hosting.bitmapImageRepForCachingDisplay(in: rect))
                    host.hosting.cacheDisplay(in: rect, to: bitmap)
                    let png = try #require(bitmap.representation(using: .png, properties: [:]))
                    let name = "\(state)-\(scheme)-\(Int(size.width)).png"
                    try png.write(to: directory.appendingPathComponent(name))
                }
            }
        }
    }
}

private struct PreviewTonAccounts: TonAccountServicing {
    static let address = "UQDxAUFadQXDd3EXGa3TLF_EF66gMc9h3_aZ0j0zXNoIYUCc"

    func tonAccount(for _: WalletID) async throws -> TonWebsiteAccount {
        TonWebsiteAccount(
            rawAddress: "0:f101415a7505c377711719add32c5fc417aea031cf61dff699d23d335cda0861",
            displayAddress: Self.address, testnetDisplayAddress: "0QDxAUFadQXDd3EXGa3TLF_EF66gMc9h3_aZ0j0zXNoIYfsW",
            publicKey: "", stateInit: ""
        )
    }

    func reviewTonTransaction(
        walletID _: WalletID, address _: String, network _: TonNetwork, requestID _: String, parameters _: String
    ) async throws -> TonWebsiteTransferReview {
        throw CancellationError()
    }

    func sendTonTransaction(
        walletID _: WalletID, review _: TonWebsiteTransferReview, approval _: UserApproval
    ) async throws -> TonWebsiteSubmission {
        throw CancellationError()
    }

    // swiftlint:disable:next function_parameter_count
    func signTonProof(
        walletID _: WalletID, address _: String, domain _: String,
        payload _: String, timestamp _: UInt64, approval _: UserApproval
    ) async throws -> Data {
        throw CancellationError()
    }
}

private struct BrowserHandoff: Decodable, IrohaConnectSigning {
    let walletURI: String
    let open: Data

    func approveConnection(
        walletID _: WalletID,
        approval _: UserApproval,
        challenge _: IrohaConnectionChallenge
    ) async throws -> IrohaConnectionProof {
        throw CancellationError()
    }

    func signTransaction(
        walletID _: WalletID,
        approval _: UserApproval,
        transaction _: IrohaReviewedTransaction
    ) async throws -> Data {
        throw CancellationError()
    }
}

@MainActor
final class ReviewSocket: IrohaSocket {
    let frames = AsyncStream<Data>.makeStream()

    func receive() async throws -> Data {
        for await frame in frames.stream {
            return frame
        }
        throw CancellationError()
    }

    func send(_: Data) async throws {}
    func close() {
        frames.continuation.finish()
    }
}
