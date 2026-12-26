import Foundation
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// History whose newest page the test sets or fails; older pages answer with
/// a fixed page. Records the cursor of every call.
final class Fix101Activity: ActivityServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var newest: ActivityPage
    private var older: ActivityPage
    private var failure: WalletError?
    private var log: [ActivityCursor?] = []

    init(newest: ActivityPage, older: ActivityPage = ActivityPage(items: [])) {
        self.newest = newest
        self.older = older
    }

    var cursors: [ActivityCursor?] { lock.withLock { log } }

    func setNewest(_ page: ActivityPage) {
        lock.withLock { newest = page }
    }

    func failNewest(_ error: WalletError?) {
        lock.withLock { failure = error }
    }

    func activity(of walletID: WalletID, assets: [AssetID]?, before cursor: ActivityCursor?, limit: Int) async throws -> ActivityPage {
        try lock.withLock {
            log.append(cursor)
            guard cursor == nil else { return older }
            if let failure { throw failure }
            return newest
        }
    }

    static func item(_ id: String, _ seconds: TimeInterval, _ status: ActivityStatus = .success) -> ActivityItem {
        ActivityItem(
            id: id, walletID: PreviewSampleData.mainWalletID, assetID: PreviewCatalog.dot.id, direction: .incoming,
            counterparty: nil, amount: amount("1", PreviewCatalog.dot.decimals), fee: nil,
            timestamp: Date(timeIntervalSince1970: seconds), status: status, hash: nil, explorerURL: nil
        )
    }
}

@MainActor
@Suite("Fix 1.0.1: Activity refresh failures and history feeds")
struct Fix101ActivityStoreTests {
    private let cursor = ActivityCursor(state: Data("older".utf8))

    private func wallets() async throws -> (WalletServices, Wallet, Wallet, Fix101Activity) {
        let scripted = Fix101Activity(
            newest: ActivityPage(items: [Fix101Activity.item("b", 400), Fix101Activity.item("a", 300)], nextCursor: cursor),
            older: ActivityPage(items: [Fix101Activity.item("z", 100)])
        )
        let services = CovM1Make.services(activity: { _ in scripted })
        let all = try await services.wallets.wallets()
        return try (
            services,
            #require(all.first { $0.id == PreviewSampleData.mainWalletID }),
            #require(all.first { $0.id == PreviewSampleData.savingsWalletID }),
            scripted
        )
    }

    @Test func partialRefreshKeepsOnlyUnavailableNetworksAndUpdatesLocalTransfers() async throws {
        let (services, main, savings, scripted) = try await wallets()
        let store = ActivityStore(services: services)
        var kusama = Fix101Activity.item("old-ksm", 200)
        kusama.assetID = PreviewCatalog.ksm.id
        scripted.setNewest(ActivityPage(items: [
            Fix101Activity.item("sent", 400, .pending), Fix101Activity.item("old-dot", 300), kusama
        ], nextCursor: cursor))
        await store.refresh(wallet: main)

        kusama.id = "new-ksm"
        kusama.timestamp = Date(timeIntervalSince1970: 500)
        let outage = [PreviewCatalog.dot.chainID: "offline"]
        scripted.setNewest(ActivityPage(items: [kusama, Fix101Activity.item("sent", 400)], unavailable: outage))
        await store.refresh(wallet: main)
        #expect(store.items.map(\.id) == ["new-ksm", "sent", "old-dot"])
        #expect(store.pendingCount == 0)
        #expect(store.unavailable == outage)
        #expect(!store.hasOlder)

        scripted.setNewest(ActivityPage(items: [Fix101Activity.item("fresh", 600)]))
        await store.refresh(wallet: main)
        #expect(store.items.map(\.id) == ["fresh"])
        #expect(store.unavailable.isEmpty)

        scripted.setNewest(ActivityPage(items: [], unavailable: outage))
        await store.refresh(wallet: savings)
        #expect(store.items.isEmpty)
    }

    @Test func aFailedRefreshKeepsTheLoadedPagesAndTheirCursor() async throws {
        let (services, main, _, scripted) = try await wallets()
        let store = ActivityStore(services: services, pageSize: 2)
        await store.refresh(wallet: main)
        #expect(store.hasOlder)

        scripted.failNewest(.network("indexer offline"))
        await store.refresh(wallet: main)
        #expect(store.state == .failed("Network problem: indexer offline"))
        #expect(store.items.map(\.id) == ["b", "a"])
        #expect(store.hasOlder, "the cursor of the rows still shown stays until a new first page replaces it")
        #expect(store.canLoadOlder)
        #expect(store.refreshFailure == "Network problem: indexer offline")

        await store.loadOlder()
        #expect(store.olderState == .loaded)
        #expect(store.items.map(\.id) == ["b", "a", "z"])
        #expect(scripted.cursors == [nil, nil, cursor])
        #expect(!store.hasOlder)

        // A refresh that works replaces the kept pages and clears the failure.
        scripted.failNewest(nil)
        scripted.setNewest(ActivityPage(items: [Fix101Activity.item("c", 500)]))
        await store.refresh(wallet: main)
        #expect(store.items.map(\.id) == ["c"])
        #expect(store.refreshFailure == nil)
        #expect(!store.hasOlder)
    }

    @Test func aFailedRefreshOfAnotherWalletKeepsNothingOfTheFirst() async throws {
        let (services, main, savings, scripted) = try await wallets()
        let store = ActivityStore(services: services, pageSize: 2)
        await store.refresh(wallet: main)
        #expect(store.hasOlder)
        scripted.failNewest(.network("indexer offline"))
        await store.refresh(wallet: savings)
        #expect(store.items.isEmpty)
        #expect(!store.hasOlder && !store.canLoadOlder)
        #expect(store.refreshFailure == nil, "with nothing on screen the empty state shows the failure")
        #expect(store.state.errorMessage == "Network problem: indexer offline")
    }

    @Test func networksWithoutAFeedComeFromTheNewestPage() async throws {
        let (services, main, savings, scripted) = try await wallets()
        let ethereum = PreviewCatalog.ethereum.id
        scripted.setNewest(ActivityPage(items: [], localOnly: [ethereum], nextCursor: cursor))
        let store = ActivityStore(services: services, pageSize: 2)
        await store.refresh(wallet: main)
        #expect(store.localOnly == [ethereum])
        #expect(store.unavailable.isEmpty)
        await store.loadOlder()
        #expect(store.localOnly == [ethereum], "an older page does not change them")
        scripted.failNewest(.network("indexer offline"))
        await store.refresh(wallet: main)
        #expect(store.localOnly == [ethereum])
        await store.refresh(wallet: savings)
        #expect(store.localOnly.isEmpty)
    }
}

extension CovM1Tests {
    /// The Activity pane after a failed refresh and with networks that have no history feed.
    @MainActor
    @Suite("Fix 1.0.1: Activity banners")
    struct Fix101ActivityViewTests {
        private func render(_ app: AppModel) async -> CovM1Window {
            app.section = .activity
            let window = CovM1Window(ActivityView(app: app), size: CGSize(width: 1400, height: 900))
            await window.pump(0.2)
            return window
        }

        @Test func aFailedRefreshIsReportedAboveTheRowsItKeptAndLoadOlderStillWorks() async throws {
            let scripted = Fix101Activity(
                newest: ActivityPage(
                    items: [Fix101Activity.item("b", 1_700_000_400), Fix101Activity.item("a", 1_700_000_300)],
                    nextCursor: ActivityCursor(state: Data("older".utf8))
                ),
                older: ActivityPage(items: [Fix101Activity.item("z", 1_700_000_100)])
            )
            let (app, _) = try await CovM1Make.unlockedApp(services: CovM1Make.services(activity: { _ in scripted }))
            scripted.failNewest(.network("indexer offline"))
            await app.refresh()
            #expect(app.activity.state == .failed("Network problem: indexer offline"))

            let window = await render(app)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Activity could not be refreshed. Network problem: indexer offline"))
            #expect(!snapshot.has("Activity could not be loaded"))
            #expect(window.tableRowCounts.contains(2))
            #expect(snapshot.button("Load Older")?.enabled == true)
            #expect(await window.press("Load Older"))
            #expect(await waitUntil { app.activity.items.count == 3 })
        }

        @Test func hiddenTestnetsDoNotLeaveActivityDetailsOrRetryBanners() async throws {
            var testnet = Fix101Activity.item("test-transfer", 1_700_000_400, .pending)
            testnet.assetID = PreviewCatalog.westend.nativeAssetID
            let scripted = Fix101Activity(newest: ActivityPage(
                items: [testnet, Fix101Activity.item("main", 1_700_000_300)],
                unavailable: [PreviewCatalog.westend.id: "Offline"]
            ))
            let settings = makeSettings()
            settings.showTestnets = true
            settings.inspectorVisible = true
            let (app, _) = try await CovM1Make.unlockedApp(services: CovM1Make.services(activity: { _ in scripted }), settings: settings)
            app.selectedActivityID = testnet.id
            let window = await render(app)
            defer { window.close() }
            #expect(app.activity.pendingCount(chains: app.portfolio.chains, showTestnets: settings.showTestnets) == 1)
            #expect(window.snapshot().has("Westend: Offline"))
            #expect(!window.snapshot().has("No Entry Selected"))

            settings.showTestnets = false
            await window.pump(0.2)
            let filtered = window.snapshot()
            #expect(app.activity.pendingCount(chains: app.portfolio.chains, showTestnets: settings.showTestnets) == 0)
            #expect(filtered.has("1 entry"))
            #expect(!filtered.has("Westend: Offline"))
            #expect(filtered.has("No Entry Selected"))
        }

        @Test func searchDoesNotLeaveAnExcludedTransferInTheInspector() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.settings.inspectorVisible = true
            app.selectedActivityID = try #require(app.activity.items.first).id
            let window = await render(app)
            defer { window.close() }
            app.searchText = "no-matching-transfer"
            await window.pump(0.2)
            #expect(window.snapshot().has("No Results"))
            #expect(window.snapshot().has("No Entry Selected"))
        }

        @Test func networksWithoutAFeedGetACalmNoteAndOnlyTransientFailuresARetry() async throws {
            let scripted = Fix101Activity(newest: ActivityPage(
                items: [Fix101Activity.item("a", 1_700_000_300)],
                unavailable: [PreviewCatalog.kusama.id: "Network problem: The history indexer is unavailable."],
                localOnly: [PreviewCatalog.sepolia.id, PreviewCatalog.ethereum.id, PreviewCatalog.polkadotAssetHub.id]
            ))
            let settings = makeSettings()
            let (app, _) = try await CovM1Make.unlockedApp(services: CovM1Make.services(activity: { _ in scripted }), settings: settings)
            let window = await render(app)
            defer { window.close() }
            var snapshot = window.snapshot()
            #expect(snapshot.has("Polkadot Asset Hub and Ethereum: Activity lists only transfers sent from this Mac."))
            #expect(snapshot.has("Kusama: Network problem: The history indexer is unavailable."))
            #expect(snapshot.nodes.filter { $0.isButtonLike && ($0.label == "Retry" || $0.title == "Retry") }.count == 1)

            settings.showTestnets = true
            await window.pump(0.2)
            snapshot = window.snapshot()
            #expect(snapshot.has("Polkadot Asset Hub, Ethereum and Sepolia: Activity lists only transfers sent from this Mac."))
        }
    }
}
