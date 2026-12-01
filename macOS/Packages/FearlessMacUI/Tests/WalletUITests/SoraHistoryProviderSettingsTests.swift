import AppKit
import Foundation
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

@MainActor
@Suite("SORA 2 Activity source")
struct SoraHistoryProviderSettingsTests {
    @Test func networksSettingsShowsThePersistedSourceAndRefreshesFromTheFirstPage() async throws {
        let suite = "fearless.tests.sora-history.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.soraHistoryProvider == .pi)

        let cursor = ActivityCursor(state: Data("old-source".utf8))
        let history = Fix101Activity(newest: ActivityPage(items: [Fix101Activity.item("pi", 1)], nextCursor: cursor))
        let base = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
        let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                                      balances: base.balances, prices: base.prices, transfers: base.transfers, activity: history)
        let app = AppModel(services: services, settings: settings)
        app.start(monitorSystem: false)
        #expect(await waitUntil { app.activity.hasOlder && app.selectedWallet != nil })
        let host = CovM2Host(NetworksSettingsTab(app: app), size: CGSize(width: 690, height: 610))
        defer { host.close() }
        #expect(await host.waitFor { $0.elements(role: .popUpButton).contains { $0.value == "Pi (default)" } })

        // A first page from the new provider may fail: even then, its Retry must start fresh.
        app.selectedActivityID = "pi"
        history.failNewest(.network("SoraMetrics unavailable"))
        await app.selectSoraHistoryProvider(.soraMetrics)
        #expect(app.activity.items.isEmpty)
        #expect(!app.activity.hasOlder)
        #expect(app.selectedActivityID == nil)
        #expect(app.activity.state.errorMessage != nil)
        #expect(AppSettings(defaults: defaults).soraHistoryProvider == .soraMetrics)
        #expect(SoraHistoryProvider.preferred(in: defaults) == .soraMetrics)
        #expect(await host.waitFor { $0.elements(role: .popUpButton).contains { $0.value == "SoraMetrics" } })

        history.failNewest(nil)
        history.setNewest(ActivityPage(items: [Fix101Activity.item("pi-again", 2)]))
        await app.selectSoraHistoryProvider(.pi)
        #expect(app.activity.items.map(\.id) == ["pi-again"])
        #expect(!history.cursors.contains(cursor))
        #expect(SoraHistoryProvider.preferred(in: defaults) == .pi)
    }
}
