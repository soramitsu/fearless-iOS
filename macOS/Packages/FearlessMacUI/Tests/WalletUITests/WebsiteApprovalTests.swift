import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletPreviewSupport
@testable import IrohaConnect
@testable import WalletCore
@testable import WalletUI

extension CovM2 {
    /// A website's request is approved with one press where Touch ID is on, and with the password elsewhere.
    @MainActor
    @Suite("Website approval")
    struct WebsiteApprovalTests {
        @Observable @MainActor
        fileprivate final class Decision {
            var approvals: [UserApproval] = []
            var declines = 0
            var ready = true
            var busy = false
        }

        private struct Control: View {
            let app: AppModel
            let decision: Decision
            var title = "Allow Connection"

            var body: some View {
                WebsiteApproval(
                    app: app, title: title, busy: decision.busy, ready: decision.ready, reason: "test the approval",
                    decline: { decision.declines += 1 }, approve: { decision.approvals.append($0) }
                ).padding()
            }
        }

        private func app(_ biometrics: BiometricsAvailability, iroha: IrohaConnectModel? = nil) async -> AppModel {
            let services = PreviewWalletServices.make(scenario: PreviewScenario(biometrics: biometrics).instant())
            let app = AppModel(services: services, settings: makeSettings(), clipboard: CovM1Make.clipboard().0, iroha: iroha)
            await app.handle(.unlocked)
            BrandFont.registerIfNeeded()
            return app
        }

        @Test func oneClickAsksForTheFingerprintAndNothingAsksBeforeIt() async throws {
            let decision = Decision()
            let host = await CovM2Host(Control(app: app(.enabled), decision: decision), size: CGSize(width: 460, height: 160))
            defer { host.close() }
            #expect(await host.waitFor { $0.button("Allow Connection")?.enabled == true })
            #expect(!host.tree.hasFragment("App password"))
            #expect(decision.approvals.isEmpty, "A request that appears must not raise the system's prompt")
            #expect(await host.press("Allow Connection"))
            #expect(decision.approvals == [.biometrics(reason: "test the approval")])

            #expect(await host.press("Use Password"))
            #expect(await host.waitFor { $0.hasFragment("App password") })
            #expect(host.tree.button("Allow Connection")?.enabled == false)
            #expect(await host.press("Use Touch ID"))
            #expect(await host.waitFor { !$0.hasFragment("App password") && $0.button("Allow Connection")?.enabled == true })

            decision.ready = false
            #expect(await host.waitFor { $0.button("Allow Connection")?.enabled == false })
            #expect(host.tree.button("Use Password") == nil)
            #expect(await host.press("Decline"))
            #expect(decision.declines == 1)
            #expect(decision.approvals.count == 1)
        }

        @Test(arguments: [BiometricsAvailability.available, .unavailable(reason: "No sensor")])
        func withoutTouchIDThePasswordFieldIsShown(biometrics: BiometricsAvailability) async throws {
            let decision = Decision()
            let host = await CovM2Host(Control(app: app(biometrics), decision: decision), size: CGSize(width: 460, height: 160))
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("App password") })
            #expect(host.tree.button("Allow Connection")?.enabled == false)
            #expect(host.tree.button("Touch ID") == nil)
            #expect(decision.approvals.isEmpty)
        }

        /// A website can replace its request at any moment. The click that was meant for the last one approves nothing.
        @Test func aRequestCannotBeApprovedInItsFirstMoment() async throws {
            let decision = Decision()
            let app = await app(.enabled)
            var shown = ContinuousClock.now
            let host = CovM2Host(Control(app: app, decision: decision), size: CGSize(width: 460, height: 160))
            defer { host.close() }
            #expect(await host.waitFor { $0.button("Allow Connection")?.enabled == true })
            #expect(ContinuousClock.now - shown >= WebsiteApproval.settling)
            // The same holds when the details of a request arrive after its sheet.
            decision.ready = false
            #expect(await host.waitFor { $0.button("Allow Connection")?.enabled == false })
            shown = .now
            decision.ready = true
            #expect(await host.waitFor { $0.button("Allow Connection")?.enabled == true })
            #expect(ContinuousClock.now - shown >= WebsiteApproval.settling)
            #expect(decision.approvals.isEmpty)
        }

        /// Too many wrong fingers lock the sensor. The password takes over without a new request.
        @Test func aPromptThatEndsTouchIDLeadsToThePassword() async throws {
            let decision = Decision()
            let app = await app(.enabled)
            let host = CovM2Host(Control(app: app, decision: decision), size: CGSize(width: 460, height: 160))
            defer { host.close() }
            #expect(await host.waitFor { $0.button("Allow Connection")?.enabled == true })
            decision.busy = true
            try await app.services.vault.setBiometricsEnabled(false, password: PreviewWalletServices.samplePassword)
            #expect(!host.tree.hasFragment("App password"))
            decision.busy = false
            #expect(await host.waitFor { $0.hasFragment("App password") })
            #expect(host.tree.button("Use Touch ID") == nil)
        }

        @Test func irohaConnectAllowsTransactionsUnlessTheUserTurnsThemOff() async throws {
            let handoff = try IrohaHandoffFixture.load()
            let socket = ReviewSocket()
            socket.frames.continuation.yield(handoff.open)
            let signer = DismissingIrohaSigner()
            let iroha = IrohaConnectModel(signer: signer, verifyNetwork: { _, _ in }, socketFactory: { _ in socket })
            defer { iroha.disconnect() }
            let app = await app(.enabled, iroha: iroha)
            let view = WebsiteConnectionsView(app: app).environment(\.staticRendering, true)
            let host = CovM2Host(view, size: CGSize(width: 590, height: 640))
            defer { host.close() }
            await iroha.open(handoff.walletURI)
            #expect(await host.waitFor { $0.button("Allow Connection")?.enabled == true })
            #expect(host.tree.hasFragment("You review and approve each transaction in Fearless."))
            #expect(await signer.approvals.isEmpty)
            try await WebsiteGalleryTests.capture(view, state: "iroha-touch-id")

            #expect(await host.press("Allow Connection"))
            #expect(await waitUntil { !iroha.busy })
            #expect(await signer.approvals == [.biometrics(reason: "connect your Taira Testnet account to the reviewed website")])
            #expect(iroha.failure == nil, "A dismissed prompt is not an error")
            #expect(await host.press("Allow this website to request Taira Testnet transactions"))
            #expect(await host.waitFor { $0.hasFragment("Fearless refuses every transaction it requests.") })
            #expect(await host.press("Allow Connection"))
            #expect(await waitUntil { !iroha.busy })
            let permissions = await signer.permissions
            #expect(permissions.count == 2 && permissions.first != permissions.last, "The switch decides what the approval grants")
        }

        @Test func aBridgeTransferShowsTheAmountAndTheRecipientOnTon() async throws {
            let vector = try IrohaBridgeFixture.load()
            let transaction = try vector.review()
            let decision = Decision()
            let app = await app(.enabled)
            let view = ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    WebsiteRequestHeader(service: .iroha, site: "test.tonswap.org", title: "Review Taira Testnet transaction")
                    IrohaTransactionDetails(transaction: transaction)
                    Control(app: app, decision: decision, title: "Sign Transaction")
                }.padding(20)
            }.environment(\.staticRendering, true)
            let host = CovM2Host(view, size: CGSize(width: 590, height: 900))
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("12.375 XOR") })
            #expect(host.tree.hasFragment("Recipient on TON Testnet"))
            #expect(host.tree.hasFragment(vector.recipient))
            #expect(host.tree.hasFragment("the bridge pays it out to the recipient"))
            try await WebsiteGalleryTests.capture(view, state: "iroha-bridge", height: 900)
        }

        @Test func aDismissedPromptLeavesTheTonRequestOpen() async throws {
            let sites = try await TestWebsites(StoppingWebsites(engine: StoppingEngine(nil), sendError: WalletError.biometricsCancelled))
            let model = sites.ton
            try await sites.bridge.request(1)
            #expect(await waitUntil { model.transferReview != nil })
            model.sendTransaction(.biometrics(reason: "test"))
            #expect(model.busy)
            #expect(await waitUntil { !model.busy })
            #expect(model.transaction != nil)
            #expect(model.failure == nil)
            #expect(await sites.bridge.replies.isEmpty, "the website still waits for the user's decision")
        }

        @Test(arguments: ["eth_sendTransaction", "solana_signAndSendTransaction"])
        func aDismissedPromptLeavesTheWalletConnectRequestOpen(method: String) async throws {
            let sites = try await TestWebsites(StoppingWebsites(engine: StoppingEngine(nil), sendError: WalletError.biometricsCancelled))
            let prompt = try #require(try await sites.request(method))
            await sites.approve(prompt)
            #expect(sites.connections.prompts == [prompt])
            #expect(sites.connections.failure == nil)
            #expect(sites.relay.answers.isEmpty, "the website still waits for the user's decision")
        }

        @Test func firstLaunchShowsTheBrowserRequestOnceOnOnboarding() {
            var window = WebsiteRequestWindow()
            #expect(window.routeChanged(to: .onboarding) == nil)
            #expect(window.requestArrived(on: .launching) == FearlessScenes.mainWindowID)
            #expect(window.routeChanged(to: .launching) == nil)
            #expect(window.routeChanged(to: .onboarding) == FearlessScenes.connectionsWindowID)
            #expect(window.routeChanged(to: .onboarding) == nil)
            #expect(window.routeChanged(to: .main) == nil)
        }

        @Test func resettingALockedWalletDiscardsItsPendingBrowserRequest() {
            var window = WebsiteRequestWindow()
            #expect(window.requestArrived(on: .launching) == FearlessScenes.mainWindowID)
            #expect(window.routeChanged(to: .locked) == FearlessScenes.mainWindowID)
            #expect(window.routeChanged(to: .onboarding) == nil)
            #expect(window.routeChanged(to: .main) == nil)
        }

        @Test func aLockedWalletShowsItsLockScreenAndThenTheRequest() {
            var window = WebsiteRequestWindow()
            #expect(window.routeChanged(to: .main) == nil, "an ordinary unlock opens no other window")
            #expect(window.requestArrived(on: .locked) == FearlessScenes.mainWindowID)
            #expect(window.routeChanged(to: .main) == FearlessScenes.connectionsWindowID)
            #expect(window.routeChanged(to: .main) == nil)
            for route in [RootRoute.main, .onboarding] {
                #expect(window.requestArrived(on: route) == FearlessScenes.connectionsWindowID)
                #expect(window.routeChanged(to: .locked) == nil, "a later lock brings nothing forward")
            }
            // A link starts the app, which learns only later that it is locked.
            #expect(window.requestArrived(on: .launching) == FearlessScenes.mainWindowID)
            #expect(window.routeChanged(to: .locked) == FearlessScenes.mainWindowID)
            #expect(window.routeChanged(to: .main) == FearlessScenes.connectionsWindowID)
            #expect(window.routeChanged(to: .main) == nil)
        }
    }
}

/// Dismisses every Touch ID prompt and keeps what it was asked.
private actor DismissingIrohaSigner: IrohaConnectSigning {
    private(set) var approvals: [UserApproval] = []
    private(set) var permissions: [Data] = []

    func approveConnection(walletID _: WalletID, approval: UserApproval, challenge: IrohaConnectionChallenge) async throws -> IrohaConnectionProof {
        approvals.append(approval)
        // The signed bytes end with the granted permissions and the relay's hash, which is the same for both approvals.
        let signed = try challenge.preimage(accountID: "account", publicKey: Data(count: 32))
        let field = try #require(signed.range(of: Data("permissions".utf8), options: .backwards))
        permissions.append(signed[field.upperBound...])
        throw WalletError.biometricsCancelled
    }

    func signTransaction(walletID _: WalletID, approval _: UserApproval, transaction _: IrohaReviewedTransaction) async throws -> Data {
        throw WalletError.biometricsCancelled
    }
}

/// Fixtures of the Connect package: a recorded browser handoff, and a transaction of the bridge at test.tonswap.org.
private func connectFixture<T: Decodable>(_ name: String, _: T.Type) throws -> T {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../FearlessMacConnect/Tests/IrohaConnectTests/Fixtures/\(name).json")
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: file))
}

struct IrohaHandoffFixture: Decodable {
    let walletURI: String
    let open: Data

    static func load() throws -> Self { try connectFixture("browser", Self.self) }
}

private struct IrohaBridgeFixture: Decodable {
    let payload, publicKey: Data
    let accountID, networkID, recipient: String
    let created: Double

    static func load() throws -> Self { try connectFixture("bridge-transfer", Self.self) }

    func review() throws -> IrohaReviewedTransaction {
        try IrohaReviewedTransaction(
            payload: payload, network: .taira, networkID: IrohaConnectNetworkID.parse(networkID).bytes, publicKey: publicKey,
            account: accountID, now: Date(timeIntervalSince1970: created / 1000 + 1), irohaHash: IrohaPairingSession.hash
        )
    }
}
