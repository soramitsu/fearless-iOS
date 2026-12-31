import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM1Tests {
    /// The main window: routes, window chrome, toolbar, search, sidebar and
    /// its status. Nothing here opens a sheet over the main window.
    @MainActor
    @Suite("Main window")
    struct CovM1MainTests {
        private func renderRoot(_ app: AppModel, size: CGSize = CGSize(width: 1280, height: 860)) async -> CovM1Window {
            let window = CovM1Window(RootView(app: app), size: size, bridgesScene: true)
            await window.pump(0.2)
            return window
        }

        private func plainApp(_ scenario: PreviewScenario) -> AppModel {
            AppModel(services: PreviewWalletServices.make(scenario: scenario.instant()), settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
        }

        // MARK: Routes and chrome

        @Test func theWindowChromeFollowsTheRoute() async throws {
            let app = plainApp(.standard)
            // Without scene bridging: the bridged toolbar keeps the title visible.
            let window = CovM1Window(RootView(app: app), size: CGSize(width: 1280, height: 860))
            await window.pump(0.2)
            defer { window.close() }
            #expect(app.route == .launching)
            #expect(window.window.titleVisibility == .hidden, "the launch screen is a brand surface")
            #expect(window.window.titlebarAppearsTransparent)
            #expect(window.window.isMovableByWindowBackground)
            #expect(!window.snapshot().nodes.contains { $0.isButtonLike })

            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .main && app.selectedWallet != nil })
            #expect(await window.settle { window.window.titleVisibility == .visible })
            #expect(!window.window.titlebarAppearsTransparent)
            #expect(!window.window.isMovableByWindowBackground)

            app.lock()
            #expect(await waitUntil { app.route == .locked })
            // The title bar goes transparent again and the last section's
            // title goes with it (SwiftUI's title bridge used to write it
            // back as visible after the chrome hid it).
            #expect(await window.settle { window.window.titlebarAppearsTransparent })
            #expect(window.window.isMovableByWindowBackground)
            #expect(await window.settle { window.window.titleVisibility == .hidden }, "the lock screen shows no section title")
            await window.pump(0.5)
            #expect(window.window.titleVisibility == .hidden, "and nothing writes it back afterwards")
            #expect(await window.waitFor("Fearless Is Locked"))
        }

        @Test func aLockedStartShowsTheLockScreenUnderABrandTitleBar() async throws {
            let app = plainApp(.locked)
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .locked })
            let window = CovM1Window(RootView(app: app), size: CGSize(width: 1280, height: 860))
            await window.pump(0.2)
            defer { window.close() }
            #expect(window.window.titleVisibility == .hidden)
            #expect(window.window.titlebarAppearsTransparent)
            #expect(window.window.isMovableByWindowBackground)
            let snapshot = window.snapshot()
            #expect(snapshot.has("Fearless Is Locked"))
            #expect(snapshot.button("Unlock")?.enabled == false, "nothing typed yet")
            #expect(!snapshot.has("TOTAL BALANCE"))
        }

        @Test func setupStepsUseAnImmersiveTitleBar() async throws {
            let app = plainApp(.emptyWalletList)
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .onboarding && app.onboarding != nil })
            #expect(app.onboarding?.mode == .firstWallet)
            let window = await renderRoot(app)
            defer { window.close() }
            #expect(window.window.titleVisibility == .hidden)
            #expect(window.window.titlebarAppearsTransparent)
            #expect(window.snapshot().nodes.contains { $0.isButtonLike })
        }

        @Test func firstLaunchShowsTheBrandWelcome() async throws {
            let app = plainApp(.firstRun)
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .onboarding && app.onboarding?.step == .welcome })
            let window = await renderRoot(app)
            defer { window.close() }
            #expect(window.window.titleVisibility == .hidden)
            #expect(window.snapshot().nodes.contains { $0.isButtonLike })
        }

        @Test func aToastAppearsAtTheBottom() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderRoot(app)
            defer { window.close() }
            app.showToast("Covm1 toast text", symbol: "checkmark")
            #expect(await window.waitFor("Covm1 toast text"))
        }

        /// Appearances written to the application, in order.
        private final class CovM1AppearanceLog: @unchecked Sendable {
            private let lock = NSLock()
            private var written: [String] = []

            func append(_ name: String) { lock.withLock { written.append(name) } }
            func removeAll() { lock.withLock { written.removeAll() } }
            var names: [String] { lock.withLock { written } }
        }

        @Test func choosingAnAppearanceAppliesItToTheApp() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderRoot(app)
            // The application's appearance is shared with the suites running
            // beside this one, and every app model that starts writes it; so
            // what this app writes is recorded as it is written, not read back later.
            let log = CovM1AppearanceLog()
            let previous = NSApplication.shared.appearance
            let observation = NSApplication.shared.observe(\.appearance, options: [.new]) { _, change in
                log.append((change.newValue ?? nil)?.name.rawValue ?? "system")
            }
            defer {
                observation.invalidate()
                window.close()
                NSApplication.shared.appearance = previous
            }
            app.settings.appearance = .dark
            #expect(await window.settle { log.names.contains(NSAppearance.Name.darkAqua.rawValue) })
            app.settings.appearance = .light
            #expect(await window.settle { log.names.contains(NSAppearance.Name.aqua.rawValue) })
            log.removeAll()
            app.settings.appearance = .system
            #expect(await window.settle { log.names.contains("system") })
        }

        @Test func chromeViewWritesOnlyWhatDiffers() {
            let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let chrome = WindowChrome.ChromeView()
            chrome.style = .immersive
            chrome.apply()
            #expect(window.titleVisibility == .visible, "without a window nothing is written")
            window.contentView = chrome
            #expect(window.titleVisibility == .hidden)
            #expect(window.titlebarAppearsTransparent)
            chrome.style = .standard
            chrome.apply()
            #expect(window.titleVisibility == .visible)
            #expect(!window.titlebarAppearsTransparent)
            #expect(!window.isMovableByWindowBackground)
            #expect(WindowChrome.Style.brand.hidesTitleBar)
            #expect(!WindowChrome.Style.standard.hidesTitleBar)
        }

        // MARK: Detail states

        @Test func walletsThatCannotLoadOfferATryAgain() async throws {
            let services = CovM1Make.services(wallets: { CovM1Wallets(base: $0, failWallets: .storage("disk full")) })
            let app = AppModel(services: services, settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .main && app.walletsError != nil })
            let window = await renderRoot(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Wallets could not be loaded"))
            #expect(snapshot.has("Could not save wallet data: disk full"))
            #expect(snapshot.nodes.contains { $0.title == "Wallet" && $0.value == "None" })
            #expect(await window.press("Try Again"))
            #expect(app.walletsError == "Could not save wallet data: disk full")
        }

        @Test func whileWalletsLoadTheWindowSaysSo() async throws {
            let gate = CovM1Gate()
            let services = CovM1Make.services(wallets: { CovM1Wallets(base: $0, walletsGate: gate) })
            let app = AppModel(services: services, settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .main })
            let window = await renderRoot(app)
            defer { window.close() }
            #expect(window.snapshot().has("Opening your wallets…"))
            await gate.open()
            #expect(await waitUntil { app.selectedWallet != nil })
            #expect(await window.waitFor("TOTAL BALANCE"))
        }

        @Test func everySectionRendersInTheDetail() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderRoot(app)
            defer { window.close() }
            let expectations: [(SidebarSection, String, String)] = [
                (.portfolio, "TOTAL BALANCE", "Search assets"),
                (.assets, "Hide zero balances", "Search assets"),
                (.activity, "Filter by status", "Search activity"),
                (.networks, "Networks", "Search networks")
            ]
            for (section, text, prompt) in expectations {
                app.section = section
                #expect(await window.waitFor(text), "\(section.title) did not render")
                #expect(window.window.title == section.title || window.window.title.isEmpty)
                if let field = window.searchField {
                    #expect(field.placeholderString == prompt, "\(section.title) search prompt")
                }
            }
        }

        @Test func typingASearchOnTheOverviewMovesToAssets() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderRoot(app)
            defer { window.close() }
            #expect(app.section == .portfolio)
            app.searchText = "usd"
            #expect(await window.settle { app.section == .assets })
            app.searchText = ""
            app.section = .activity
            app.searchText = "dot"
            await window.pump(0.1)
            #expect(app.section == .activity, "only the overview hands the search to Assets")
        }

        @Test func changingCurrencyOrTestnetsReloads() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = CovM1Window(RootView(app: app), size: CGSize(width: 1280, height: 860))
            defer { window.close() }
            await window.pump(0.3)
            // One view update hands each change to the model; the reload itself
            // needs no layout, so it is awaited without laying the window out.
            app.settings.fiatCode = "eur"
            #expect(await window.settle(timeout: 60) { app.portfolio.priceCurrency == FiatCurrency.named("eur") })
            #expect(await waitUntil { !app.portfolio.isRefreshing })
            #expect(app.portfolio.chainSync[PreviewCatalog.westend.id] == nil)
            app.settings.showTestnets = true
            #expect(await window.settle(timeout: 60) { app.portfolio.chainSync[PreviewCatalog.westend.id] != nil })
            #expect(await waitUntil { app.portfolio.chainSync[PreviewCatalog.westend.id] == .synced })
        }

        @Test func theToolbarCarriesTheTotalAndTheSwitches() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderRoot(app)
            defer { window.close() }
            #expect((window.window.toolbar?.items.count ?? 0) >= 5)
            let snapshot = window.windowSnapshot()
            #expect(snapshot.labeled("Total portfolio value")?.value == app.totalValueText)
            #expect(snapshot.labeled("Total portfolio value")?.help.hasPrefix("Total value of Main Wallet in") == true)
            #expect(!snapshot.has("Show the inspector") && !snapshot.has("Hide the inspector"), "the overview has no inspector")
            #expect(await pressInWindow(window, "Hide Balances"))
            #expect(app.settings.balancesHidden)
            await window.pump(0.1)
            #expect(window.windowSnapshot().labeled("Total portfolio value")?.value == "Hidden")

            app.section = .assets
            await window.pump(0.2)
            #expect(window.windowSnapshot().has("Hide the inspector"))
            #expect(await pressInWindow(window, "Inspector"))
            #expect(!app.settings.inspectorVisible)
        }

        private func pressInWindow(_ window: CovM1Window, _ label: String) async -> Bool {
            guard let button = window.windowSnapshot().button(label) else { return false }
            let pressed = button.press()
            await window.pump(0.05)
            return pressed
        }

        // MARK: Toolbar actions

        /// The toolbar on its own: without the main window's sheet presenter,
        /// Send and Receive change the model and nothing is put on screen.
        private func renderToolbar(_ app: AppModel) async -> CovM1Window {
            let window = CovM1Window(Color.clear.frame(width: 900, height: 200).toolbar { MainToolbar(app: app) }, size: CGSize(width: 900, height: 200), bridgesScene: true)
            await window.pump(0.2)
            return window
        }

        @Test func theToolbarSendsReceivesAndRefreshes() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderToolbar(app)
            defer { window.close() }
            let snapshot = window.windowSnapshot()
            #expect(snapshot.button("Send")?.enabled == true)
            #expect(snapshot.button("Send")?.help == "Send (⇧⌘S)")
            #expect(snapshot.button("Receive")?.help == "Receive (⇧⌘R)")
            #expect(snapshot.button("Refresh")?.help == "Refresh balances and activity (⌘R)")
            #expect(snapshot.button("Hide Balances")?.help == "Hide balances (⇧⌘H)")

            try await pressToolbarButton(window, "Send")
            guard case .send(let send) = app.sheet else {
                Issue.record("Send must open the send sheet")
                return
            }
            #expect(send.wallet.id == PreviewSampleData.mainWalletID)
            app.dismissSheet()

            try await pressToolbarButton(window, "Receive")
            guard case .receive(let receive) = app.sheet else {
                Issue.record("Receive must open the receive sheet")
                return
            }
            #expect(receive.wallet.id == PreviewSampleData.mainWalletID)
            app.dismissSheet()

            let before = try #require(app.portfolio.lastUpdated)
            try await pressToolbarButton(window, "Refresh")
            #expect(await waitUntil { (app.portfolio.lastUpdated ?? before) > before && !app.portfolio.isRefreshing })
        }

        /// Presses a toolbar button. AppKit hosts these: it acts on the press
        /// and reports it as refused, so the tests assert the effect.
        private func pressToolbarButton(_ window: CovM1Window, _ label: String) async throws {
            let button = try #require(window.windowSnapshot().button(label), "\(label) is not in the toolbar")
            button.press()
            await window.pump(0.05)
        }

        @Test func aWatchOnlyWalletsToolbarCannotSend() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.watchWalletID)
            app.settings.balancesHidden = true
            let window = await renderToolbar(app)
            defer { window.close() }
            let snapshot = window.windowSnapshot()
            #expect(snapshot.button("Send")?.enabled == false)
            #expect(snapshot.button("Receive")?.enabled == true)
            #expect(snapshot.button("Hide Balances")?.help == "Show balances (⇧⌘H)")
            #expect(snapshot.labeled("Total portfolio value")?.value == "Hidden")
            #expect(snapshot.labeled("Total portfolio value")?.help.hasPrefix("Total value of Treasury (watch) in") == true)
        }

        @Test func whileBalancesLoadTheRefreshButtonIsOff() async throws {
            let gate = CovM1Gate()
            let services = CovM1Make.services(balances: { CovM1Balances(base: $0, gate: gate, heldChains: [PreviewCatalog.polygon.id]) })
            let (app, _) = try await CovM1Make.startedApp(services: services)
            #expect(await waitUntil { app.portfolio.isRefreshing })
            let window = await renderToolbar(app)
            defer { window.close() }
            let busy = window.windowSnapshot()
            #expect(busy.button("Refresh") == nil, "the arrows give way to a spinner that cannot be pressed")
            let spinner = try #require(busy.labeled("Refreshing"))
            #expect(spinner.role == "AXBusyIndicator")
            #expect(!spinner.enabled)
            #expect(spinner.help == "Refresh balances and activity (⌘R)")
            #expect(busy.labeled("Total portfolio value")?.value == "—", "no total before the prices arrive")
            await gate.open()
            #expect(await waitUntil { !app.portfolio.isRefreshing })
            #expect(await window.settle { window.windowSnapshot().button("Refresh")?.enabled == true })
        }

        // MARK: Sidebar

        @Test func theSidebarListsTheSectionsWithBadges() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(.balanceFailure)
            let window = await renderRoot(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            for title in ["Portfolio", "Assets", "Activity", "Polkaswap", "Networks", "Wallet", "Manage"] {
                #expect(snapshot.has(title), "\(title) is missing from the sidebar")
            }
            #expect(app.activity.pendingCount == 1)
            #expect(app.portfolio.failedChains.count == 1)
            #expect(snapshot.has("1 network unavailable"))
        }

        @Test func selectingASidebarRowChangesTheSection() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderRoot(app)
            defer { window.close() }
            let sidebar = try #require(CovM1AX.tables(in: window.host).first { $0.numberOfRows == 7 })
            sidebar.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
            #expect(await window.settle { app.section == .activity })
            sidebar.selectRowIndexes(IndexSet(integer: 4), byExtendingSelection: false)
            #expect(await window.settle { app.section == .polkaswap })
            #expect(await window.waitFor("Polkaswap unavailable"))
            sidebar.selectRowIndexes(IndexSet(integer: 6), byExtendingSelection: false)
            #expect(await window.settle { app.section == .networks })
        }

        @Test func theSidebarStatusReportsEachSyncState() async throws {
            func status(_ app: AppModel) async -> CovM1Snapshot {
                let window = CovM1Window(SidebarStatus(app: app), size: CGSize(width: 240, height: 60))
                defer { window.close() }
                await window.pump(0.05)
                return window.snapshot()
            }
            let (healthy, _) = try await CovM1Make.unlockedApp()
            let upToDate = await status(healthy)
            #expect(upToDate.has("Up to date"))
            #expect(upToDate.has("Updated "))
            healthy.portfolio.reset()
            let notSynced = await status(healthy)
            #expect(notSynced.has("Not synced"))
            #expect(notSynced.has("Balances have not been loaded yet"))

            let (oneFailed, _) = try await CovM1Make.unlockedApp(.balanceFailure)
            #expect(await status(oneFailed).has("1 network unavailable"))
            let (twoFailed, _) = try await CovM1Make.unlockedApp(PreviewScenario(failingChains: [PreviewCatalog.kusama.id, PreviewCatalog.ethereum.id]))
            #expect(await status(twoFailed).has("2 networks unavailable"))

            let gate = CovM1Gate()
            let services = CovM1Make.services(balances: { CovM1Balances(base: $0, gate: gate, heldChains: [PreviewCatalog.polygon.id]) })
            let (syncing, _) = try await CovM1Make.startedApp(services: services)
            #expect(await waitUntil { syncing.portfolio.syncCounts.done + syncing.portfolio.syncCounts.failed == syncing.portfolio.syncCounts.total - 1 })
            let counts = syncing.portfolio.syncCounts
            #expect(await status(syncing).has("\(counts.done + counts.failed) / \(counts.total)"))
            await gate.open()
            #expect(await waitUntil { !syncing.portfolio.isRefreshing })
        }

        @Test func theSidebarLockButtonLocks() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = CovM1Window(SidebarStatus(app: app), size: CGSize(width: 240, height: 60))
            defer { window.close() }
            await window.pump(0.05)
            #expect(await window.press("Lock Fearless"))
            #expect(await waitUntil { app.route == .locked })
        }

        @Test func theWalletSwitcherDescribesTheSelection() async throws {
            func switcher(_ app: AppModel) async -> CovM1Snapshot {
                let window = CovM1Window(WalletSwitcher(app: app), size: CGSize(width: 240, height: 60))
                defer { window.close() }
                await window.pump(0.05)
                return window.snapshot()
            }
            let (main, _) = try await CovM1Make.unlockedApp()
            // The menu's label is one element: its value names the selected wallet.
            func selected(_ snapshot: CovM1Snapshot) -> String? {
                snapshot.nodes.first { $0.title == "Wallet" }?.value
            }
            let first = await switcher(main)
            #expect(selected(first) == "Main Wallet")
            #expect(first.nodes.first { $0.title == "Wallet" }?.help == "Switch wallet (⌘1 to ⌘9) or add one")

            let (savings, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.savingsWalletID)
            #expect(selected(await switcher(savings)) == "Savings")

            let (watch, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.watchWalletID)
            #expect(selected(await switcher(watch)) == "Treasury (watch)")

            #expect(selected(await switcher(plainApp(.standard))) == "None")

            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            try await services.wallets.deleteWallet(PreviewSampleData.savingsWalletID)
            try await services.wallets.deleteWallet(PreviewSampleData.watchWalletID)
            let (single, _) = try await CovM1Make.unlockedApp(services: services)
            #expect(single.wallets.count == 1)
            #expect(selected(await switcher(single)) == "Main Wallet")
        }
    }
}
