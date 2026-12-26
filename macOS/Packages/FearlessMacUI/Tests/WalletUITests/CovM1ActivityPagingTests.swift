import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// History whose older pages can be held, failed or replaced. The newest
/// page always comes from the wrapped service.
final class CovM1OlderHistory: ActivityServicing, @unchecked Sendable {
    private let base: any ActivityServicing
    private let lock = NSLock()
    private var gate: CovM1Gate?
    private var failures = 0
    private var replacements: [@Sendable (ActivityCursor) -> ActivityPage] = []

    init(base: any ActivityServicing) {
        self.base = base
    }

    /// Older pages wait for this gate from now on.
    func hold(with gate: CovM1Gate?) {
        lock.withLock { self.gate = gate }
    }

    /// The next `count` older pages fail.
    func failNext(_ count: Int) {
        lock.withLock { failures = count }
    }

    /// The next older page is what `page` makes of the cursor it was asked with.
    func answerNext(_ page: @escaping @Sendable (ActivityCursor) -> ActivityPage) {
        lock.withLock { replacements.append(page) }
    }

    func activity(of walletID: WalletID, assets: [AssetID]?, before cursor: ActivityCursor?, limit: Int) async throws -> ActivityPage {
        guard let cursor else {
            return try await base.activity(of: walletID, assets: assets, before: nil, limit: limit)
        }
        let (gate, fails, replacement) = lock.withLock { () -> (CovM1Gate?, Bool, (@Sendable (ActivityCursor) -> ActivityPage)?) in
            let fails = failures > 0
            failures = max(failures - 1, 0)
            return (self.gate, fails, fails || replacements.isEmpty ? nil : replacements.removeFirst())
        }
        if let gate { await gate.wait() }
        if fails { throw WalletError.network("history service down") }
        if let replacement { return replacement(cursor) }
        return try await base.activity(of: walletID, assets: assets, before: cursor, limit: limit)
    }
}

extension CovM1Tests {
    /// The bar under the activity table: how far back the list goes, Load
    /// Older, and what it says while an older page loads or after it failed.
    @MainActor
    @Suite("Activity paging footer")
    struct CovM1ActivityPagingTests {
        private func render(_ app: AppModel) async -> CovM1Window {
            app.section = .activity
            let window = CovM1Window(ActivityView(app: app), size: CGSize(width: 1400, height: 1000))
            await window.pump(0.2)
            return window
        }

        /// The long sample history behind a service the test can steer.
        private func longHistoryApp() async throws -> (AppModel, CovM1OlderHistory) {
            let base = PreviewWalletServices.make(scenario: PreviewScenario.longHistory.instant())
            let history = CovM1OlderHistory(base: base.activity)
            let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                                          balances: base.balances, prices: base.prices, transfers: base.transfers, activity: history)
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            return (app, history)
        }

        private func shownCount(_ app: AppModel) -> Int {
            ActivityFilter(showTestnets: app.settings.showTestnets)
                .apply(to: app.activity.rows(assets: app.portfolio.assets, chains: app.portfolio.chains)).count
        }

        @Test func aSecondaryClickOnAnEntryBuildsItsMenu() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            let table = try #require(CovM1AX.tables(in: window.host).first { $0.numberOfRows == shownCount(app) })
            // The table opens sorted by date: its first row is the newest entry.
            let newest = try #require(ActivityFilter(showTestnets: false)
                .apply(to: app.activity.rows(assets: app.portfolio.assets, chains: app.portfolio.chains))
                .max { $0.sortDate < $1.sortDate })
            let chain = try #require(newest.chain)
            let menu = try #require(window.contextMenu(forRow: 0, in: table))
            #expect(menu.items.map(\.title).filter { !$0.isEmpty } == ["Copy Address", "Copy Transaction Hash", "Send \(newest.symbol)…", "Receive on \(chain.name)…", "Show in \(chain.explorer?.name ?? "Explorer")"])
            #expect(await window.choose("Send \(newest.symbol)…", in: menu))
            guard case .send(let send) = app.sheet else {
                Issue.record("Send must open the send sheet")
                return
            }
            #expect(send.assetID == newest.item.assetID)
            app.dismissSheet()
            #expect(await window.choose("Receive on \(chain.name)…", in: menu))
            guard case .receive(let receive) = app.sheet else {
                Issue.record("Receive must open the receive sheet")
                return
            }
            #expect(receive.chainID == chain.id)
        }

        @Test func aShortHistoryHasNoFooter() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            #expect(!app.activity.hasOlder)
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.button("Load Older") == nil)
            #expect(!snapshot.has("Showing activity since"))
            #expect(!snapshot.has("All activity is shown."))
        }

        @Test func aLongHistoryLoadsOlderPagesUntilAllIsShown() async throws {
            let (app, _) = try await longHistoryApp()
            #expect(app.activity.hasOlder)
            let window = await render(app)
            defer { window.close() }
            let oldest = try #require(app.activity.oldestLoaded)
            let first = window.snapshot()
            #expect(first.has("Showing activity since \(oldest.formatted(date: .abbreviated, time: .omitted))"))
            #expect(first.button("Load Older")?.enabled == true)
            #expect(first.button("Load Older")?.help == "Load the next \(ActivityPage.defaultLimit) older entries")
            #expect(first.has("\(shownCount(app)) entries"))

            var loaded = app.activity.items.count
            #expect(await window.press("Load Older"))
            #expect(await waitUntil { app.activity.olderState == .loaded && app.activity.items.count > loaded })
            #expect(app.activity.hasOlder, "254 entries take three pages")
            let older = try #require(app.activity.oldestLoaded)
            #expect(older < oldest)
            #expect(await window.waitFor("Showing activity since \(older.formatted(date: .abbreviated, time: .omitted))"))

            loaded = app.activity.items.count
            #expect(await window.press("Load Older"))
            #expect(await waitUntil { !app.activity.hasOlder && app.activity.items.count > loaded })
            #expect(app.activity.items.count == 254)
            #expect(await window.waitFor("All activity is shown."))
            let last = window.snapshot()
            #expect(last.button("Load Older") == nil, "nothing older is left to ask for")
            #expect(last.has("\(shownCount(app)) entries"))
        }

        @Test func whileAnOlderPageLoadsTheFooterSaysSo() async throws {
            let (app, history) = try await longHistoryApp()
            let gate = CovM1Gate()
            history.hold(with: gate)
            let window = await render(app)
            defer { window.close() }
            let loaded = app.activity.items.count
            #expect(await window.press("Load Older"))
            #expect(await waitUntil { app.activity.olderState.isLoading })
            #expect(await window.waitFor("Loading older activity…"))
            #expect(window.snapshot().button("Load Older")?.enabled == false, "one older page at a time")
            #expect(app.activity.items.count == loaded)
            await gate.open()
            #expect(await waitUntil { app.activity.olderState == .loaded && app.activity.items.count > loaded })
            #expect(await window.settle { window.snapshot().button("Load Older")?.enabled == true })
        }

        @Test func anOlderPageThatFailsOffersATryAgain() async throws {
            let (app, history) = try await longHistoryApp()
            history.failNext(1)
            let window = await render(app)
            defer { window.close() }
            let loaded = app.activity.items.count
            #expect(await window.press("Load Older"))
            #expect(await waitUntil { app.activity.olderState == .failed("Network problem: history service down") })
            #expect(await window.waitFor("Older activity could not be loaded. Network problem: history service down"))
            let failed = window.snapshot()
            #expect(failed.button("Load Older") == nil)
            #expect(failed.button("Try Again")?.enabled == true)
            #expect(app.activity.items.count == loaded, "what was loaded stays")
            #expect(await window.press("Try Again"))
            #expect(await waitUntil { app.activity.olderState == .loaded && app.activity.items.count > loaded })
            #expect(await window.settle { window.snapshot().button("Load Older") != nil })
            #expect(!window.snapshot().has("Older activity could not be loaded."))
        }

        @Test func aNetworkWhoseOlderHistoryFailedIsNamedAndRetriedWithLoadOlder() async throws {
            let (app, history) = try await longHistoryApp()
            // The page arrives without Kusama's rows and continues from the same place.
            history.answerNext { cursor in
                ActivityPage(items: [], unavailable: [PreviewCatalog.kusama.id: "The indexer timed out."], nextCursor: cursor)
            }
            let window = await render(app)
            defer { window.close() }
            let loaded = app.activity.items.count
            #expect(await window.press("Load Older"))
            #expect(await waitUntil { app.activity.olderPageUnavailable[PreviewCatalog.kusama.id] != nil })
            #expect(await window.waitFor("Kusama: older activity could not be loaded. The indexer timed out."))
            #expect(app.activity.firstPageUnavailable.isEmpty)
            #expect(window.snapshot().button("Retry")?.enabled == true)
            #expect(await window.press("Retry"))
            #expect(await waitUntil { app.activity.olderPageUnavailable.isEmpty && app.activity.items.count > loaded })
            #expect(await window.settle { !window.contains("older activity could not be loaded") })
        }

        @Test func retryRefreshesBothSoraFeedsWhenTheSurvivingFeedHasEnded() async throws {
            let (app, history) = try await longHistoryApp()
            history.answerNext { _ in
                ActivityPage(items: [], unavailable: [.soraMainnet: "The transfer archive is unavailable."], nextCursor: nil)
            }
            let window = await render(app)
            defer { window.close() }
            #expect(await window.press("Load Older"))
            #expect(await waitUntil { !app.activity.hasOlder && app.activity.olderPageUnavailable[.soraMainnet] != nil })
            #expect(await window.press("Retry"))
            #expect(await waitUntil { app.activity.olderPageUnavailable.isEmpty && app.activity.hasOlder })
        }

        @Test func withNothingOlderLeftTheFailedNetworksRetryIsOff() async throws {
            let (app, history) = try await longHistoryApp()
            // The last page: one network did not answer and no network has more.
            history.answerNext { _ in
                ActivityPage(items: [], unavailable: [ChainID("covm1-unlisted"): "No answer."], nextCursor: nil)
            }
            let window = await render(app)
            defer { window.close() }
            #expect(await window.press("Load Older"))
            #expect(await waitUntil { !app.activity.hasOlder && app.activity.olderState == .loaded })
            #expect(await window.waitFor("A network: older activity could not be loaded. No answer."), "a network outside the catalog has no name")
            let snapshot = window.snapshot()
            #expect(snapshot.button("Retry")?.enabled == false)
            #expect(snapshot.has("All activity is shown."))
            #expect(snapshot.button("Load Older") == nil)
        }
    }
}
