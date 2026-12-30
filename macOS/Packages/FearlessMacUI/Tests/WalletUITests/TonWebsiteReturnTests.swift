import FearlessWalletConnect
import Foundation
import Testing
import WalletCore
import WalletPreviewSupport
@testable import TonConnect
@testable import WalletUI

extension CovM2 {
    /// A website sends its request over the bridge and then opens the wallet with nothing but the session's id.
    @Suite("Returning to a connected TON website")
    @MainActor
    struct TonWebsiteReturnTests {
        private let session = String(repeating: "a", count: 64)
        private let store = InMemoryWalletConnectStore()
        private let services: WalletServices

        init() {
            let base = PreviewWalletServices.make(scenario: .standard.instant())
            services = WalletServices(
                vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes, balances: base.balances, prices: base.prices,
                transfers: base.transfers, activity: base.activity, solanaDApps: nil, evmTransactions: nil,
                tonAccounts: StoppingWebsites(engine: StoppingEngine(nil))
            )
        }

        private func returnLink(_ id: String) throws -> URL {
            try #require(URL(string: "fearless-tc://?id=\(id)&ret=back"))
        }

        /// The wallet as it starts: it has read nothing from the keychain yet.
        private func launch(_ bridge: TestTonBridge = .init()) -> TonWebsitesModel {
            TonWebsitesModel(services: services, transport: TonConnectTransport(bridge: bridge, store: store))
        }

        private func connect() async throws {
            let transport = TonConnectTransport(bridge: TestTonBridge(), store: store)
            try transport.start()
            defer { transport.stop() }
            let wallet = try #require(await services.wallets.wallets().first { $0.hasRecoveryPhrase })
            let request = "%7B%22manifestUrl%22%3A%22https%3A%2F%2Fshop.example%2Fmanifest.json%22%2C%22items%22%3A%5B%7B%22name%22%3A%22ton_addr%22%7D%5D%7D"
            let proposal = try await transport.prepare(TonConnectRequest.parse("tc://?v=2&id=\(session)&r=\(request)"))
            try await transport.approve(proposal, walletID: wallet.id, address: "0:" + String(repeating: "ab", count: 32),
                                        publicKey: String(repeating: "cd", count: 32), stateInit: "AQ==")
        }

        @Test func lockedWalletAsksForAnUnlockThenShowsTheRequest() async throws {
            try await connect()
            let bridge = TestTonBridge()
            let model = launch(bridge)
            await model.openFromBrowser(try returnLink(session))
            model.vaultChanged(.locked)
            #expect(model.notice?.contains("Unlock your wallet") == true)
            #expect(model.failure == nil && model.pending == nil && model.presentation == 1)

            model.vaultChanged(.unlocked)
            #expect(model.notice?.contains("shop.example") == true)
            #expect(model.failure == nil && model.presentation == 1)

            try await bridge.request(1)
            #expect(await waitUntil { model.transferReview != nil })
            #expect(model.transaction?.session.site == "shop.example")
            #expect(model.notice == nil && model.failure == nil && model.presentation == 2)

            // Opening the wallet again keeps the request under review.
            await model.openFromBrowser(try returnLink(session))
            #expect(model.transferReview != nil && model.notice == nil && model.failure == nil)
        }

        @Test func unknownSessionSaysHowToConnectAgain() async throws {
            let model = launch()
            model.vaultChanged(.locked)
            await model.openFromBrowser(try returnLink(session))
            #expect(model.failure == nil && model.presentation == 1)
            model.vaultChanged(.unlocked)
            #expect(model.failure?.contains("connect it again") == true)
            #expect(model.notice == nil && model.presentation == 2)

            // The same when the wallet is already open.
            model.failure = nil
            await model.openFromBrowser(try returnLink(session))
            #expect(model.failure?.contains("connect it again") == true && model.presentation == 3)
        }

        @Test func lockingForgetsTheReturn() async throws {
            let model = launch()
            model.vaultChanged(.locked)
            await model.openFromBrowser(try returnLink(session))
            model.vaultChanged(.uninitialized)
            model.vaultChanged(.unlocked)
            #expect(model.failure == nil && model.notice == nil && model.presentation == 1)
        }
    }
}
