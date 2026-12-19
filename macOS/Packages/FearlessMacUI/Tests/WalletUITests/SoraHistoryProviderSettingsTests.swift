import AppKit
import Foundation
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM2 {
    @MainActor
    @Suite("SORA 2 Activity source")
    struct SoraHistoryProviderSettingsTests {
        @Test func upgradesDiscardTheOldProviderChoiceAndShowTheAutomaticBackup() async throws {
            let suite = "fearless.tests.sora-history.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("soraMetrics", forKey: "fearless.sora.historyProvider")
            let settings = AppSettings(defaults: defaults)
            #expect(defaults.object(forKey: "fearless.sora.historyProvider") == nil)

            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let app = AppModel(services: services, settings: settings)
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.selectedWallet != nil })
            let host = CovM2Host(NetworksSettingsTab(app: app), size: CGSize(width: 690, height: 610))
            defer { host.close() }
            #expect(await host.waitFor { tree in
                tree.elements.contains {
                    $0.label.contains("Fearless uses SoraMetrics if Pi is unavailable.") ||
                        $0.value.contains("Fearless uses SoraMetrics if Pi is unavailable.")
                }
            })
            #expect(!host.tree.elements(role: .popUpButton).contains { $0.label == "Activity history source" })
        }
    }
}
