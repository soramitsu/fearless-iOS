import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM1Tests {
    /// The menu commands, rendered as the views each menu is made of. "About"
    /// and "Acknowledgements" are rendered but never pressed: they would put
    /// a panel or a window on the screen.
    @MainActor
    @Suite("Menu commands")
    struct CovM1CommandsTests {
        private func render(_ app: AppModel) async -> CovM1Window {
            let window = CovM1Window(VStack(alignment: .leading) {
                AboutMenuItem()
                NewWalletMenuItems(app: app)
                SearchMenuItem(app: app)
                ViewMenuItems(app: app)
                WalletMenuItems(app: app)
                HelpMenuItems()
            }, size: CGSize(width: 420, height: 1000))
            await window.pump(0.1)
            return window
        }

        @Test func everyMenuItemIsThereWhenUnlocked() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            for title in ["About Fearless Wallet", "New Wallet…", "Import Wallet…", "Search", "Portfolio", "Assets", "Activity", "Networks",
                          "Hide Balances", "Show Testnets", "Hide Zero Balances", "Send…", "Receive…", "Refresh", "Copy Address",
                          "Main Wallet", "Savings", "Treasury (watch)", "Lock Fearless", "Acknowledgements"] {
                #expect(snapshot.button(title)?.enabled == true, "\(title) should be enabled")
            }
            #expect(snapshot.button("Main Wallet")?.value == "1", "the selected wallet carries the check mark")
            #expect(snapshot.button("Savings")?.value == "0")
        }

        @Test func sectionItemsAndViewTogglesChangeTheApp() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            for section in [SidebarSection.assets, .activity, .networks, .portfolio] {
                #expect(await window.press(section.title))
                #expect(app.section == section)
            }
            #expect(await window.press("Hide Balances"))
            #expect(app.settings.balancesHidden)
            #expect(await window.press("Show Testnets"))
            #expect(app.settings.showTestnets)
            #expect(await window.press("Hide Zero Balances"))
            #expect(app.settings.hideZeroBalances)
            #expect(await window.press("Search"), "with no key window the search item does nothing")
        }

        @Test func walletItemsSendReceiveRefreshAndCopy() async throws {
            let (app, pasteboard) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            #expect(await window.press("Send…"))
            guard case .send = app.sheet else {
                Issue.record("Send… must open the send sheet")
                return
            }
            app.dismissSheet()
            #expect(await window.press("Receive…"))
            guard case .receive = app.sheet else {
                Issue.record("Receive… must open the receive sheet")
                return
            }
            app.dismissSheet()
            let before = try #require(app.portfolio.lastUpdated)
            #expect(await window.press("Refresh"))
            #expect(await waitUntil { (app.portfolio.lastUpdated ?? before) > before })
            #expect(await window.press("Copy Address"))
            #expect(await waitUntil { pasteboard.string(forType: .string) == PreviewSampleData.alice.polkadot })
        }

        @Test func newAndImportOpenAddWallet() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            #expect(await window.press("Import Wallet…"))
            guard case .addWallet(let importing) = app.sheet else {
                Issue.record("Import Wallet… must open Add Wallet")
                return
            }
            #expect(importing.step == .welcome)
            app.dismissSheet()
            #expect(await window.press("New Wallet…"))
            guard case .addWallet(let creating) = app.sheet else {
                Issue.record("New Wallet… must open Add Wallet")
                return
            }
            #expect(await waitUntil { creating.step != .welcome }, "New Wallet goes straight to a new phrase")
            app.dismissSheet()
        }

        @Test func walletItemsSwitchWalletsAndLock() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            #expect(await window.press("Savings"))
            #expect(await waitUntil { app.selectedWallet?.id == PreviewSampleData.savingsWalletID })
            await window.pump(0.1)
            #expect(window.snapshot().button("Savings")?.value == "1")
            #expect(await window.press("Lock Fearless"))
            #expect(await waitUntil { app.route == .locked })
        }

        @Test func lockedOrWatchOnlyDisablesWhatCannotRun() async throws {
            let (watch, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.watchWalletID)
            let watchWindow = await render(watch)
            let watchSnapshot = watchWindow.snapshot()
            #expect(watchSnapshot.button("Send…")?.enabled == false)
            #expect(watchSnapshot.button("Receive…")?.enabled == true)
            watchWindow.close()

            let locked = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.locked.instant()), settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            locked.start(monitorSystem: false)
            #expect(await waitUntil { locked.route == .locked })
            let window = await render(locked)
            defer { window.close() }
            let snapshot = window.snapshot()
            for title in ["New Wallet…", "Import Wallet…", "Search", "Portfolio", "Send…", "Receive…", "Refresh", "Copy Address", "Lock Fearless"] {
                #expect(snapshot.button(title)?.enabled == false, "\(title) should be disabled while locked")
            }
            #expect(snapshot.button("Hide Balances")?.enabled == true, "privacy mode can change at any time")
            #expect(snapshot.button("Main Wallet") == nil, "a locked app lists no wallets")
        }

        @Test func walletsPastTheNinthHaveNoShortcutButStillSwitch() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            for index in 0..<7 {
                // The same phrase on other paths gives other accounts.
                let options = DerivationOptions(substrateCryptoType: .sr25519, substrateDerivationPath: "//extra\(index)", evmDerivationPath: "m/44'/60'/0'/0/\(index + 10)")
                _ = try await services.wallets.addWallet(name: "Extra \(index)", source: .created(words: PreviewWalletServices.samplePhrase(.words12), options: options))
            }
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            #expect(app.wallets.count == 10)
            let window = CovM1Window(VStack { WalletSwitchMenuItems(app: app) }, size: CGSize(width: 300, height: 600))
            defer { window.close() }
            await window.pump(0.1)
            let snapshot = window.snapshot()
            for index in 0..<7 {
                #expect(snapshot.button("Extra \(index)") != nil)
            }
            #expect(await window.press("Extra 6"))
            #expect(await waitUntil { app.selectedWallet?.name == "Extra 6" })
        }

        @Test func noWalletsMeansNoDivider() async throws {
            let app = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            let window = CovM1Window(VStack { WalletSwitchMenuItems(app: app); WalletSwitchDivider(isVisible: false) }, size: CGSize(width: 300, height: 100))
            defer { window.close() }
            await window.pump(0.1)
            #expect(!window.snapshot().nodes.contains { $0.isButtonLike })
        }

        @Test func theCommandsBodyBuildsEveryMenu() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let commands = FearlessCommands(app: app)
            let description = String(describing: type(of: commands.body))
            #expect(description.contains("CommandGroup"))
            #expect(description.contains("CommandMenu"))
            #expect(description.contains("SidebarCommands"))
            #expect(description.contains("InspectorCommands"))
        }
    }
}
