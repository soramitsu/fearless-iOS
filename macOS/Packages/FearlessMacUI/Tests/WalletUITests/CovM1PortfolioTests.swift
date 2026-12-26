import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM1Tests {
    /// The overview in the states the gallery does not reach.
    @MainActor
    @Suite("Portfolio view")
    struct CovM1PortfolioTests {
        private func render(_ app: AppModel, width: CGFloat = 1180, height: CGFloat = 1400) async -> CovM1Window {
            let window = CovM1Window(PortfolioView(app: app), size: CGSize(width: width, height: height))
            await window.pump(0.1)
            return window
        }

        @Test func aWalletWithoutBackupShowsTheBannerThatOpensTheBackup() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.savingsWalletID)
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("“Savings” is not backed up."))
            #expect(await window.press("Back Up Now"))
            guard case .backup = app.sheet else {
                Issue.record("Back Up Now must open the backup sheet")
                return
            }
        }

        @Test func cardsOfferTheirWayToTheFullSections() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            for title in ["All Assets", "Manage", "All Activity", "Send", "Receive"] {
                #expect(snapshot.button(title)?.enabled == true, "\(title) is missing")
            }
            #expect(snapshot.button("ETH, Ethereum,")?.help == "Show ETH on Ethereum in Assets")
            #expect(snapshot.nodes.filter { $0.isButtonLike && $0.help.hasPrefix("Show ") && $0.help.hasSuffix(" in Assets") }.count == 5)
            let newest = try #require(app.activity.items.first)
            #expect(newest.status == .pending)
            #expect(snapshot.nodes.filter { $0.isButtonLike && ($0.label.hasPrefix("Sent,") || $0.label.hasPrefix("Received,") || $0.label.hasPrefix("Staking reward,")) }.count == 6)
        }

        @Test func cardButtonsMoveToTheirSections() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            #expect(await window.press("All Assets"))
            #expect(app.section == .assets)
            #expect(await window.press("Manage"))
            #expect(app.section == .networks)
            #expect(await window.press("All Activity"))
            #expect(app.section == .activity)

            app.section = .portfolio
            #expect(await window.press("DOT, Polkadot,"))
            #expect(app.selectedAssetID == PreviewCatalog.dot.id)
            #expect(app.section == .assets)

            app.section = .portfolio
            let newest = try #require(app.activity.items.first)
            #expect(await window.press("Sent,"))
            #expect(app.selectedActivityID == newest.id)
            #expect(app.section == .activity)
        }

        @Test func sendAndReceiveOpenTheirSheets() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            #expect(await window.press("Send"))
            guard case .send = app.sheet else {
                Issue.record("Send must open the send sheet")
                return
            }
            app.dismissSheet()
            #expect(app.sheet == nil)
            #expect(await window.press("Receive"))
            guard case .receive(let model) = app.sheet else {
                Issue.record("Receive must open the receive sheet")
                return
            }
            #expect(model.wallet.id == PreviewSampleData.mainWalletID)
        }

        @Test func aWatchOnlyWalletCannotSend() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.watchWalletID)
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.button("Send")?.enabled == false)
            #expect(snapshot.button("Receive")?.enabled == true)
            #expect(!snapshot.has("Back Up Now"), "a watch-only wallet has no phrase to back up")
            #expect(!snapshot.has("Ethereum, Synced"), "the watch-only wallet has no EVM account")
        }

        @Test func failingPricesShowAWarningAndEmptyCharts() async throws {
            let services = CovM1Make.services(prices: { CovM1Prices(base: $0, fail: .network("price feed down")) })
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Prices are unavailable: Network problem: price feed down"))
            #expect(snapshot.has("Nothing with a price to show yet."))
            #expect(snapshot.has("No holdings with a price yet."))
            #expect(snapshot.labeled("Total balance")?.value == "—")
            #expect(!snapshot.has("Change in 24 hours"))
            #expect(await window.press("Retry"))
            #expect(await waitUntil { !app.portfolio.isRefreshing })
            #expect(app.portfolio.priceError == "Network problem: price feed down")
        }

        @Test func aFallingPortfolioShowsTheDrop() async throws {
            let services = CovM1Make.services(prices: { CovM1Prices(base: $0, negateChanges: true) })
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            #expect(app.summary.change < 0)
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.labeled("Change in 24 hours")?.value.hasPrefix("Down ") == true)
        }

        @Test func aRisingPortfolioShowsTheGain() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            #expect(app.summary.change > 0)
            let window = await render(app)
            defer { window.close() }
            #expect(window.snapshot().labeled("Change in 24 hours")?.value.hasPrefix("Up ") == true)
        }

        @Test func twoFailingNetworksAreCountedWithARetryEach() async throws {
            let scenario = PreviewScenario(failingChains: [PreviewCatalog.kusama.id, PreviewCatalog.polkadot.id])
            let (app, _) = try await CovM1Make.unlockedApp(scenario)
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Live · 2 networks unavailable"))
            #expect(snapshot.count("Unavailable") >= 2)
            #expect(snapshot.has("Network problem"))
            #expect(snapshot.nodes.filter { $0.text.contains("Kusama") && $0.text.contains("Unavailable") }.count == 1)
            #expect(app.portfolio.failedChains.count == 2)
        }

        @Test func aFailedNetworksRetryAsksEveryNetworkAgain() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(.balanceFailure)
            let window = CovM1Window(NetworkStatusCard(app: app), size: CGSize(width: 460, height: 520))
            defer { window.close() }
            await window.pump(0.1)
            // The row is one element: the network, its retry and its state.
            let row = try #require(window.snapshot().nodes.first { $0.text.contains("Kusama") && $0.text.contains("Unavailable") })
            #expect(row.text.contains("Network problem"), "the reason is part of the row")
            let before = try #require(app.portfolio.lastUpdated)
            #expect(row.press())
            #expect(await waitUntil { (app.portfolio.lastUpdated ?? before) > before && !app.portfolio.isRefreshing })
            #expect(app.portfolio.failedChains.map(\.chain.id) == [PreviewCatalog.kusama.id], "the network still fails after the retry")
        }

        @Test func networksStillSyncingShowProgressAndLoadingCards() async throws {
            let gate = CovM1Gate()
            let services = CovM1Make.services(balances: { CovM1Balances(base: $0, gate: gate, heldChains: [PreviewCatalog.ethereum.id]) })
            let (app, _) = try await CovM1Make.startedApp(services: services)
            #expect(await waitUntil { app.portfolio.syncCounts.done > 0 && app.portfolio.isRefreshing })
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            let counts = app.portfolio.syncCounts
            #expect(counts.done + counts.failed < counts.total)
            #expect(snapshot.has("\(counts.done + counts.failed) / \(counts.total)"))
            #expect(snapshot.has("Ethereum, Syncing") || snapshot.has("Syncing"))
            #expect(snapshot.count("Loading balances…") >= 3, "hero, allocation and holdings wait for prices")
            await gate.open()
            #expect(await waitUntil { !app.portfolio.isRefreshing })
            #expect(await window.waitFor("Live · updated"))
        }

        @Test func testnetsTurnedOnShowUnsyncedRowsUntilTheNextRefresh() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.settings.showTestnets = true
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Westend"))
            #expect(snapshot.has("Testnet"))
            #expect(snapshot.has("—"))
            #expect(app.portfolio.chainSync[PreviewCatalog.westend.id] == nil)
        }

        @Test func allocationGroupsByNetwork() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app)
            defer { window.close() }
            #expect(window.snapshot().has("DOT: $"))
            #expect(await window.press("Networks"))
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.has("Polkadot Asset Hub: $"))
            #expect(snapshot.has("BNB Smart Chain: $"))
            #expect(!snapshot.has("DOT: $"))
        }

        @Test func allocationFoldsWhatHasNoColourIntoOther() async throws {
            // A priced testnet asset is the eighth symbol and sits on a network outside the chart's order.
            let services = CovM1Make.services(
                prices: { CovM1Prices(base: $0, extra: ["westend-test": 2]) },
                catalog: { CovM1Catalog(base: $0, priceIDs: [PreviewCatalog.wnd.id: "westend-test"]) }
            )
            let settings = makeSettings()
            settings.showTestnets = true
            let (app, _) = try await CovM1Make.unlockedApp(services: services, settings: settings)
            let window = await render(app)
            defer { window.close() }
            #expect(window.snapshot().has("Other: $"))
            #expect(await window.press("Networks"))
            await window.pump(0.1)
            #expect(window.snapshot().has("Other: $"))
        }

        @Test func privacyModeKeepsSharesAndDropsAmounts() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = CovM1Window(PortfolioView(app: app).environment(\.balancesHidden, true), size: CGSize(width: 1180, height: 1400))
            defer { window.close() }
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.labeled("Total balance")?.value == "Hidden")
            #expect(snapshot.nodes.contains { $0.label.hasPrefix("ETH: ") && !$0.label.contains("$") })
        }

        @Test func aNarrowWindowStacksTheCards() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await render(app, width: 560, height: 2400)
            defer { window.close() }
            let snapshot = window.snapshot()
            for heading in ["Allocation", "Top Holdings", "Networks", "Recent Activity"] {
                #expect(snapshot.nodes.contains { $0.role == "AXHeading" && $0.label == heading }, "\(heading) is missing")
            }
        }

        @Test func beforeTheFirstSyncTheHeroWaitsForNetworks() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.portfolio.reset()
            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Waiting for networks"))
            #expect(snapshot.has("Nothing with a price to show yet."))
            #expect(snapshot.labeled("Total balance")?.value == "—")
        }

        @Test func networkCardWithoutAWalletWaitsForNetworks() async throws {
            let app = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            let window = CovM1Window(NetworkStatusCard(app: app), size: CGSize(width: 420, height: 300))
            defer { window.close() }
            await window.pump(0.1)
            #expect(window.snapshot().has("Loading networks…"))
        }

        @Test func recentActivityReportsLoadingFailureAndAnEmptyHistory() async throws {
            let gate = CovM1Gate()
            let loading = CovM1Make.services(activity: { CovM1Activity(base: $0, gate: gate) })
            let (loadingApp, _) = try await CovM1Make.startedApp(services: loading)
            #expect(await waitUntil { loadingApp.activity.state == .loading })
            let first = CovM1Window(RecentActivityCard(app: loadingApp), size: CGSize(width: 420, height: 300))
            await first.pump(0.1)
            #expect(first.snapshot().has("Loading activity…"))
            first.close()
            await gate.open()

            let failing = CovM1Make.services(activity: { CovM1Activity(base: $0, fail: .network("indexer offline")) })
            let (failingApp, _) = try await CovM1Make.unlockedApp(services: failing)
            let second = CovM1Window(RecentActivityCard(app: failingApp), size: CGSize(width: 420, height: 300))
            await second.pump(0.1)
            #expect(second.snapshot().has("Network problem: indexer offline"))
            second.close()

            let empty = CovM1Make.services(activity: { CovM1Activity(base: $0, page: ActivityPage(items: [])) })
            let (emptyApp, _) = try await CovM1Make.unlockedApp(services: empty)
            let third = CovM1Window(RecentActivityCard(app: emptyApp), size: CGSize(width: 420, height: 300))
            await third.pump(0.1)
            #expect(third.snapshot().has("No activity yet."))
            third.close()
        }

        @Test func recentActivityRowsShowStatusOnlyWhenNotConfirmed() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let rows = app.activity.rows(assets: app.portfolio.assets, chains: app.portfolio.chains)
            let pending = try #require(rows.first { $0.item.status == .pending })
            let failed = try #require(rows.first { $0.item.status == .failed })
            let confirmed = try #require(rows.first { $0.item.status == .success && $0.item.direction == .incoming })
            let window = CovM1Window(VStack {
                RecentActivityRow(row: pending)
                RecentActivityRow(row: failed)
                RecentActivityRow(row: confirmed)
            }, size: CGSize(width: 420, height: 200))
            defer { window.close() }
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.nodes.contains { $0.label.hasPrefix("Sent,") && $0.label.contains("Pending") })
            #expect(snapshot.nodes.contains { $0.label.hasPrefix("Sent,") && $0.label.contains("Failed") })
            #expect(snapshot.nodes.contains { $0.text.hasPrefix("Received,") && !$0.text.contains("Confirmed") && $0.text.contains("plus") },
                    "\(snapshot.nodes.map(\.text).filter { !$0.isEmpty })")
        }
    }
}
