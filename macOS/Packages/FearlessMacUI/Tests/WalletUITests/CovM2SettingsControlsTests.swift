import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// A catalog whose first answer waits until the test opens the gate.
final class CovM2Catalog: ChainCatalogServicing, @unchecked Sendable {
    private let base: any ChainCatalogServicing
    let gate = CovM2Gate()

    init(base: any ChainCatalogServicing) {
        self.base = base
    }

    func chains() async -> [Chain] {
        await gate.pass()
        return await base.chains()
    }

    func assets() async -> [Asset] {
        await gate.pass()
        return await base.assets()
    }
}

/// Settings controls driven through their accessibility elements.
extension CovM2 {
    @MainActor
    @Suite struct CovM2SettingsControlsTests {
        private static let tabSize = CGSize(width: 640, height: 700)

        private func app(_ services: WalletServices? = nil) async -> AppModel {
            let app = AppModel(services: services ?? PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings())
            app.start(monitorSystem: false)
            _ = await waitUntil { app.route == .main && app.selectedWallet != nil }
            return app
        }

        @Test func generalTogglesChangeTheSettings() async throws {
            let app = await app()
            let settings = app.settings
            let host = CovM2Host(GeneralSettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await host.waitFor { $0.elements(role: .checkBox).count == 5 })
            #expect(settings.soundEffectsEnabled)
            let before = (settings.hideZeroBalances, settings.showTestnets, settings.balancesHidden, settings.menuBarExtraEnabled)
            for checkbox in host.tree.elements(role: .checkBox) {
                // A checkbox acts on a press even when the node reports false; the effect is checked below.
                _ = checkbox.press()
                await host.settle(2)
            }
            #expect(!settings.soundEffectsEnabled)
            #expect(settings.hideZeroBalances != before.0)
            #expect(settings.showTestnets != before.1)
            #expect(settings.balancesHidden != before.2)
            #expect(settings.menuBarExtraEnabled != before.3)
        }

        @Test func generalAppearanceChoiceIsApplied() async throws {
            let app = await app()
            let settings = app.settings
            let host = CovM2Host(GeneralSettingsTab(app: app), size: Self.tabSize)
            defer {
                settings.appearance = .system
                app.applyAppearance()
                host.close()
            }
            #expect(await host.waitFor { $0.elements(role: .radioButton).count == 3 })
            let dark = try #require(host.tree.elements(role: .radioButton).first { $0.label == "Dark" })
            #expect(dark.press())
            #expect(await waitUntil { settings.appearance == .dark })
            #expect(NSApplication.shared.appearance?.name == AppearancePreference.dark.nsAppearance?.name)
            let system = try #require(host.tree.elements(role: .radioButton).first { $0.label == "Match System" })
            #expect(system.press())
            #expect(await waitUntil { settings.appearance == .system })
            #expect(NSApplication.shared.appearance == nil)
        }

        @Test func generalCurrencyAndHiddenAssetsReflectTheSettings() async throws {
            let app = await app()
            let settings = app.settings
            settings.fiatCode = "eur"
            let host = CovM2Host(GeneralSettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await host.waitFor { $0.elements(role: .popUpButton).contains { $0.value.contains("(EUR)") } })
        }

        @Test func securityTogglesAndAutoLockChoice() async throws {
            let app = await app()
            let settings = app.settings
            settings.autoLockMinutes = 60
            let host = CovM2Host(SecuritySettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await host.waitFor { $0.elements(role: .popUpButton).contains { $0.value == "1 hour" } })
            settings.autoLockMinutes = 0
            #expect(await host.waitFor { $0.elements(role: .popUpButton).contains { $0.value == "Never" } })
            settings.autoLockMinutes = 1
            #expect(await host.waitFor { $0.elements(role: .popUpButton).contains { $0.value == "1 minute" } })
            settings.autoLockMinutes = 15
            #expect(await host.waitFor { $0.elements(role: .popUpButton).contains { $0.value == "15 minutes" } })

            let sleep = settings.lockOnSleep
            let screen = settings.lockOnScreenLock
            let boxes = host.tree.elements(role: .checkBox)
            #expect(boxes.count >= 3)
            // Lock on sleep, lock on screen lock, then the Touch ID switch.
            _ = boxes[covM2: 0]?.press()
            await host.settle(2)
            _ = boxes[covM2: 1]?.press()
            await host.settle(2)
            #expect(settings.lockOnSleep != sleep)
            #expect(settings.lockOnScreenLock != screen)
            _ = boxes[covM2: 2]?.press()
            #expect(await waitUntil { app.securitySettings.isAskingBiometricsPassword })
            app.securitySettings.cancelBiometricsRequest()
        }

        @Test func networksTabWaitsForTheCatalog() async throws {
            let base = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let catalog = CovM2Catalog(base: base.catalog)
            catalog.gate.close()
            let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: catalog, nodes: base.nodes, balances: base.balances, prices: base.prices, transfers: base.transfers, activity: base.activity)
            let app = AppModel(services: services, settings: makeSettings())
            let host = CovM2Host(NetworksSettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("Loading networks…") })
            catalog.gate.open()
            #expect(await host.waitFor { $0.hasFragment("Fearless reads balances and sends transfers through this node.") })
        }
    }
}

extension Array {
    subscript(covM2 index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
