import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM1Tests {
    /// The menu bar extra's panel in every app phase, its label and the
    /// acknowledgements window. "Quit", "Open Fearless" and "Receive…" are
    /// never pressed: they would quit the test runner or activate it.
    @MainActor
    @Suite("Menu bar panel")
    struct CovM1MenuBarTests {
        private func render(_ app: AppModel) async -> CovM1Window {
            let window = CovM1Window(MenuBarPanel(app: app), size: CGSize(width: 340, height: 440))
            await window.pump(0.1)
            return window
        }

        @Test func theEyeButtonTogglesPrivacyMode() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            #expect(window.snapshot().labeled("Total balance")?.value == app.totalValueText)
            #expect(await window.press("Hide balances"))
            #expect(app.settings.balancesHidden)
            await window.pump(0.1)
            let hidden = window.snapshot()
            #expect(hidden.labeled("Total balance")?.value == "Hidden")
            #expect(hidden.button("Show balances")?.help == "Show balances")
            #expect(await window.press("Show balances"))
            #expect(!app.settings.balancesHidden)
        }

        @Test func copyingAnAddressUsesTheNetworksAddress() async throws {
            let (app, pasteboard) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            #expect(await window.press("Copy Ethereum Address"))
            #expect(await waitUntil { pasteboard.string(forType: .string) == PreviewSampleData.evmAccount0 })
            #expect(app.toast?.text == "Ethereum address copied")
        }

        @Test func lockingFromThePanelHidesTheWallet() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            #expect(await window.press("Lock"))
            #expect(await waitUntil { app.route == .locked })
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.has("Locked"))
            #expect(snapshot.has("Unlock Fearless to see your balance and addresses."))
            #expect(snapshot.button("Open to Unlock") != nil)
            #expect(snapshot.button("Lock") == nil)
            #expect(snapshot.button("Hide balances") == nil)
            #expect(!snapshot.has("Main Wallet"))
            #expect(snapshot.labeled("Total balance") == nil)
        }

        @Test func duringSetupThePanelPointsToTheWindow() async throws {
            let app = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.firstRun.instant()), settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .onboarding })
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Setup"))
            #expect(snapshot.has("Finish setting up Fearless in its window."))
            #expect(snapshot.has("Fearless Wallet"))
        }

        @Test func beforeTheVaultAnswersThePanelIsStarting() async throws {
            let app = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            #expect(app.route == .launching)
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Starting…"))
            #expect(snapshot.button("Open to Unlock") != nil)
        }

        @Test func aWatchOnlyWalletOffersOnlyItsNetwork() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.watchWalletID)
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Watch-only"))
            #expect(snapshot.has("Treasury (watch)"))
            #expect(snapshot.button("Copy Polkadot Address") != nil)
            #expect(snapshot.button("Copy Ethereum Address") == nil)
        }

        @Test func withoutPricesThePanelOmitsTheChange() async throws {
            let services = CovM1Make.services(prices: { CovM1Prices(base: $0, fail: .network("down")) })
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.labeled("Total balance")?.value == "—")
            #expect(!snapshot.has("24h"))
        }

        @Test func theMenuBarLabelIsTheCrest() async throws {
            let window = CovM1Window(MenuBarLabel(), size: CGSize(width: 40, height: 30))
            defer { window.close() }
            await window.pump(0.1)
            #expect(window.snapshot().has("Fearless Wallet"))
        }

        @Test func acknowledgementsCreditTheFontAndTheIcons() async throws {
            let window = CovM1Window(AcknowledgementsView(), size: CGSize(width: 560, height: 2400))
            defer { window.close() }
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.has("Fearless Wallet"))
            #expect(snapshot.has("Open source under the Apache License 2.0."))
            #expect(snapshot.has("Figtree"))
            #expect(snapshot.has("SIL Open Font License 1.1"))
            #expect(snapshot.has("Network and token icons"))
            // The licence itself is selectable text, which the reader lists by role only.
            #expect(BrandFont.licenceText != nil || snapshot.has("The licence file is missing from this build."))
        }
    }
}
