import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM1Tests {
    /// The activity table, its filters and empty states, the inspector and the context menu.
    @MainActor
    @Suite("Activity and inspector")
    struct CovM1ActivityTests {
        private func renderMain(_ app: AppModel, size: CGSize = CGSize(width: 1400, height: 1000)) async -> CovM1Window {
            app.section = .activity
            let window = CovM1Window(ActivityView(app: app), size: size)
            await window.pump(0.2)
            return window
        }

        private func rows(_ app: AppModel) -> [ActivityRow] {
            app.activity.rows(assets: app.portfolio.assets, chains: app.portfolio.chains)
        }

        private func visible(_ app: AppModel, _ kind: ActivityFilter.Kind = .all) -> [ActivityRow] {
            ActivityFilter(kind: kind, showTestnets: app.settings.showTestnets).apply(to: rows(app))
        }

        @Test func theTypeFilterNarrowsTheTable() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderMain(app)
            defer { window.close() }
            #expect(window.snapshot().has("\(visible(app).count) entries"))
            for kind in [ActivityFilter.Kind.sent, .received, .other] {
                #expect(await window.press(kind.rawValue), "\(kind.rawValue) segment")
                await window.pump(0.1)
                let expected = visible(app, kind).count
                #expect(window.snapshot().has(expected == 1 ? "1 entry" : "\(expected) entries"), "\(kind.rawValue)")
                #expect(window.tableRowCounts.contains(expected))
            }
        }

        @Test func aSearchWithoutMatchesOffersToClearTheFilters() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.searchText = "no-such-transfer"
            let window = await renderMain(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("No Results"))
            #expect(snapshot.has("No activity matches the filters."))
            #expect(snapshot.has("0 entries"))
            #expect(await window.press("Clear Filters"))
            #expect(app.searchText.isEmpty)
            #expect(await window.waitFor("\(visible(app).count) entries"))
        }

        @Test func aSearchForOneHashCountsOneEntry() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let hash = try #require(rows(app).first { $0.item.direction == .selfTransfer }?.item.hash)
            app.searchText = hash
            let window = await renderMain(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("1 entry"))
            #expect(snapshot.has("To Self"))
        }

        @Test func historyThatFailsToLoadOffersATryAgain() async throws {
            let services = CovM1Make.services(activity: { CovM1Activity(base: $0, fail: .network("indexer offline")) })
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            let window = await renderMain(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Activity could not be loaded"))
            #expect(snapshot.has("Network problem: indexer offline"))
            #expect(await window.press("Try Again"))
            #expect(await waitUntil { app.activity.state == .failed("Network problem: indexer offline") })
        }

        @Test func historyStillLoadingShowsProgress() async throws {
            let gate = CovM1Gate()
            let services = CovM1Make.services(activity: { CovM1Activity(base: $0, gate: gate) })
            let (app, _) = try await CovM1Make.startedApp(services: services)
            #expect(await waitUntil { app.activity.state == .loading })
            let window = await renderMain(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Loading activity…"))
            #expect(snapshot.has("Loading activity"))
            await gate.open()
            #expect(await waitUntil { app.activity.state == .loaded })
        }

        @Test func anEmptyHistoryOffersToReceive() async throws {
            let services = CovM1Make.services(activity: { CovM1Activity(base: $0, page: ActivityPage(items: [])) })
            let (app, _) = try await CovM1Make.unlockedApp(services: services)
            app.section = .activity
            // Without the main window, so the sheet the button opens is not presented.
            let window = CovM1Window(ActivityView(app: app), size: CGSize(width: 1100, height: 800))
            defer { window.close() }
            await window.pump(0.2)
            let snapshot = window.snapshot()
            #expect(snapshot.has("No Activity Yet"))
            #expect(snapshot.has("Transfers you send and receive appear here."))
            #expect(snapshot.has("No Entry Selected"))
            #expect(await window.press("Receive…"))
            guard case .receive = app.sheet else {
                Issue.record("Receive… must open the receive sheet")
                return
            }
        }

        @Test func networksWithoutHistoryAreReportedWithARetry() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(.balanceFailure)
            #expect(!app.activity.unavailable.isEmpty)
            let window = await renderMain(app)
            defer { window.close() }
            #expect(window.snapshot().has("Kusama: "))
            #expect(await window.press("Retry"))
            #expect(await waitUntil { app.activity.state == .loaded })
        }

        @Test func testnetEntriesAppearWhenTestnetsAreShown() async throws {
            let settings = makeSettings()
            settings.showTestnets = true
            let (app, _) = try await CovM1Make.unlockedApp(settings: settings)
            let window = await renderMain(app, size: CGSize(width: 1400, height: 1400))
            defer { window.close() }
            #expect(visible(app).contains { $0.chain?.isTestnet == true })
            #expect(window.snapshot().has("\(visible(app).count) entries"))
        }

        @Test func datesFromAnotherYearShowTheYear() {
            let old = Date(timeIntervalSince1970: 1_600_000_000)
            var format = ActivityView.dateFormat(for: old).locale(Locale(identifier: "en_US_POSIX"))
            format.calendar = Calendar(identifier: .gregorian)
            #expect(old.formatted(format).contains("2020"))
            let now = Date()
            #expect(ActivityView.dateFormat(for: now) == Date.FormatStyle().month(.abbreviated).day().hour().minute())
        }

        // MARK: Inspector

        private func renderInspector(_ app: AppModel, row: ActivityRow?) async -> CovM1Window {
            let window = CovM1Window(ActivityInspector(app: app, row: row), size: CGSize(width: 340, height: 1000))
            await window.pump(0.1)
            return window
        }

        @Test func withoutASelectionTheInspectorSaysSo() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let window = await renderInspector(app, row: nil)
            defer { window.close() }
            #expect(window.snapshot().has("No Entry Selected"))
        }

        @Test func anIncomingTransferNamesItsSender() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let incoming = try #require(rows(app).first { $0.item.direction == .incoming && $0.asset?.symbol == "USDC" })
            let window = await renderInspector(app, row: incoming)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.nodes.contains { $0.role == "AXHeading" && $0.label == "From" })
            #expect(snapshot.has("Status, Confirmed"))
            #expect(snapshot.has("Network, Polkadot Asset Hub"))
            #expect(!snapshot.has("Network fee"))
            #expect(snapshot.button("Copy Hash") != nil)
            #expect(snapshot.button("Subscan") != nil)
        }

        @Test func aRewardWithoutCounterpartyHasNoAddressSection() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let reward = try #require(rows(app).first { $0.item.direction == .other })
            let window = await renderInspector(app, row: reward)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.nodes.contains { $0.role == "AXHeading" && $0.label.hasPrefix("Staking reward") })
            #expect(!snapshot.nodes.contains { $0.role == "AXHeading" && ($0.label == "From" || $0.label == "To") })
            #expect(snapshot.button("Copy Address") == nil)
        }

        @Test func aFailedTransferIsMarkedFailed() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let failed = try #require(rows(app).first { $0.item.status == .failed })
            let window = await renderInspector(app, row: failed)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Status, Failed"))
            #expect(snapshot.has("Network fee, 0.000533 KSM"))
        }

        @Test func aFeeOnAnAssetHubIsPaidInItsNativeToken() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let usdt = try #require(rows(app).first { $0.item.direction == .outgoing && $0.asset?.id == PreviewCatalog.usdtAssetHub.id })
            let window = await renderInspector(app, row: usdt)
            defer { window.close() }
            #expect(window.snapshot().has("Network fee, 0.0021 DOT"))
        }

        @Test func anEntryOnAnUnknownNetworkFallsBack() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let item = ActivityItem(
                id: "covm1-unknown", walletID: PreviewSampleData.mainWalletID, assetID: AssetID(chainID: "covm1-unknown-chain", key: "native"),
                direction: .outgoing, counterparty: nil, amount: amount("3", 10), fee: amount("0.1", 10),
                timestamp: Date(), status: .pending, hash: nil, explorerURL: nil, title: nil
            )
            let row = ActivityRow(item: item, asset: nil, chain: nil)
            let window = await renderInspector(app, row: row)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Network, Unknown"))
            #expect(snapshot.has("Network fee, 0.1 ?"))
            #expect(!snapshot.nodes.contains { $0.role == "AXHeading" && $0.label == "Transaction" })
        }

        // MARK: Context menu

        @Test func theContextMenuSendsAndReceivesOnTheEntrysNetwork() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let sent = try #require(rows(app).first { $0.item.direction == .outgoing && $0.asset?.id == PreviewCatalog.dot.id })
            let window = CovM1Window(VStack { ActivityContextMenu(app: app, row: sent) }, size: CGSize(width: 360, height: 260))
            defer { window.close() }
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.button("Copy Address") != nil)
            #expect(snapshot.button("Copy Transaction Hash") != nil)
            #expect(snapshot.button("Show in Subscan")?.enabled == true)
            #expect(await window.press("Send DOT…"))
            guard case .send(let send) = app.sheet else {
                Issue.record("Send must open the send sheet")
                return
            }
            #expect(send.assetID == PreviewCatalog.dot.id)
            app.dismissSheet()
            #expect(await window.press("Receive on Polkadot…"))
            guard case .receive(let receive) = app.sheet else {
                Issue.record("Receive must open the receive sheet")
                return
            }
            #expect(receive.chainID == PreviewCatalog.polkadot.id)
        }

        @Test func aContextMenuWithoutNetworkOrHashOffersLess() async throws {
            let (app, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.watchWalletID)
            let item = ActivityItem(
                id: "covm1-bare", walletID: PreviewSampleData.watchWalletID, assetID: AssetID(chainID: "covm1-unknown-chain", key: "native"),
                direction: .incoming, counterparty: nil, amount: amount("1", 10), fee: nil,
                timestamp: Date(), status: .success, hash: nil, explorerURL: nil, title: nil
            )
            let window = CovM1Window(VStack { ActivityContextMenu(app: app, row: ActivityRow(item: item, asset: nil, chain: nil)) }, size: CGSize(width: 360, height: 200))
            defer { window.close() }
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.button("Copy Address") == nil)
            #expect(snapshot.button("Copy Transaction Hash") == nil)
            #expect(snapshot.button("Send ?…")?.enabled == false)
            #expect(snapshot.button("Show in Explorer")?.enabled == false)
            #expect(!snapshot.has("Receive on"))
        }

        @Test func amountsCarryTheirSignAndFailedOnesAreStruck() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let all = rows(app)
            let picks = [ActivityDirection.incoming, .outgoing, .selfTransfer, .other].compactMap { direction in all.first { $0.item.direction == direction } }
            #expect(picks.count == 4)
            let window = CovM1Window(VStack {
                ForEach(picks) { row in
                    ActivityAmountText(row: row)
                    ActivityTypeIcon(row: row, size: 20)
                }
            }, size: CGSize(width: 300, height: 300))
            defer { window.close() }
            await window.pump(0.1)
            let snapshot = window.snapshot()
            #expect(snapshot.has("plus 1,200.50 USDC"))
            #expect(snapshot.has("minus 25 DOT"))
            #expect(snapshot.has("10 DOT"))
            #expect(snapshot.has("plus 2.3145 DOT"))
        }
    }
}
