import Foundation
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Wraps the preview history and holds every older-page request until
/// released, or fails the next ones.
private final class OlderPageGate: ActivityServicing, @unchecked Sendable {
    let base: any ActivityServicing
    private let lock = NSLock()
    private var held: [CheckedContinuation<Void, Never>] = []
    private var calls = 0
    private var failures = 0
    private var holding = true

    init(base: any ActivityServicing, holding: Bool = true) {
        self.base = base
        self.holding = holding
    }

    var waiting: Int { lock.withLock { held.count } }
    var olderCalls: Int { lock.withLock { calls } }

    func failNext(_ count: Int) {
        lock.withLock { failures = count }
    }

    func release() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            let all = held
            held = []
            return all
        }
        for continuation in continuations {
            continuation.resume()
        }
    }

    func activity(of walletID: WalletID, assets: [AssetID]?, before cursor: ActivityCursor?, limit: Int) async throws -> ActivityPage {
        if cursor != nil {
            let (hold, fail) = lock.withLock { () -> (Bool, Bool) in
                calls += 1
                defer { failures = max(failures - 1, 0) }
                return (holding, failures > 0)
            }
            if hold {
                await withCheckedContinuation { continuation in
                    lock.withLock { held.append(continuation) }
                }
            }
            if fail { throw WalletError.network("The history service did not answer.") }
        }
        return try await base.activity(of: walletID, assets: assets, before: cursor, limit: limit)
    }
}

/// Answers with fixed pages in order, whatever the cursor.
private final class ScriptedActivity: ActivityServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var pages: [ActivityPage]

    init(_ pages: [ActivityPage]) {
        self.pages = pages
    }

    func activity(of walletID: WalletID, assets: [AssetID]?, before cursor: ActivityCursor?, limit: Int) async throws -> ActivityPage {
        lock.withLock { pages.isEmpty ? ActivityPage(items: []) : pages.removeFirst() }
    }
}

@MainActor
@Suite("Activity paging")
struct ActivityPagingTests {
    private struct Setup {
        let services: WalletServices
        let main: Wallet
        let savings: Wallet
    }

    private func setup(activity wrap: (any ActivityServicing) -> any ActivityServicing) async throws -> Setup {
        let base = PreviewWalletServices.make(scenario: PreviewScenario.longHistory.instant())
        let services = WalletServices(
            vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
            balances: base.balances, prices: base.prices, transfers: base.transfers,
            activity: wrap(base.activity)
        )
        let wallets = try await base.wallets.wallets()
        return try Setup(
            services: services,
            main: #require(wallets.first { $0.id == PreviewSampleData.mainWalletID }),
            savings: #require(wallets.first { $0.id == PreviewSampleData.savingsWalletID })
        )
    }

    private func isNewestFirst(_ items: [ActivityItem]) -> Bool {
        items.map(\.timestamp) == items.map(\.timestamp).sorted(by: >)
    }

    @Test func loadOlderAppendsPagesUntilTheHistoryEnds() async throws {
        let fixture = try await Fixture.make(.longHistory)
        let store = ActivityStore(services: fixture.services)
        await store.refresh(wallet: fixture.wallet)
        #expect(store.state == .loaded)
        #expect(store.items.count == 100)
        #expect(store.hasOlder && store.canLoadOlder)
        #expect(store.olderState == .idle)
        let firstPage = store.items

        await store.loadOlder()
        #expect(store.items.count == 200)
        #expect(Array(store.items.prefix(100)) == firstPage, "older entries go after the newest page")
        #expect(store.olderState == .loaded)
        await store.loadOlder()
        #expect(store.items.count == 254)
        #expect(!store.hasOlder && !store.canLoadOlder)
        #expect(Set(store.items.map(\.id)).count == 254)
        #expect(isNewestFirst(store.items))
        #expect(store.items.allSatisfy { $0.walletID == PreviewSampleData.mainWalletID })

        await store.loadOlder()
        #expect(store.items.count == 254, "nothing more to load")

        // Filters and search see every loaded page.
        let rows = store.rows(assets: fixture.store.assets, chains: fixture.store.chains)
        let oldest = try #require(rows.last)
        #expect(oldest.item.id == "preview-older-239")
        let oldestHash = try #require(oldest.item.hash)
        #expect(ActivityFilter(search: oldestHash).apply(to: rows).map(\.id) == [oldest.id])
        #expect(ActivityFilter(kind: .other, showTestnets: true).apply(to: rows).count == 3 + 60)
        #expect(ActivityFilter(status: .failed, showTestnets: true).apply(to: rows).count == 1 + 11)
    }

    @Test func refreshStartsAgainFromTheNewestPage() async throws {
        let fixture = try await Fixture.make(.longHistory)
        let store = ActivityStore(services: fixture.services)
        await store.refresh(wallet: fixture.wallet)
        await store.loadOlder()
        #expect(store.items.count == 200)
        await store.refresh(wallet: fixture.wallet)
        #expect(store.items.count == 100)
        #expect(store.olderState == .idle)
        #expect(store.canLoadOlder)
        await store.loadOlder()
        #expect(store.items.count == 200)
    }

    @Test func aShortHistoryHasNoOlderPage() async throws {
        let fixture = try await Fixture.make()
        let store = ActivityStore(services: fixture.services)
        await store.refresh(wallet: fixture.wallet)
        #expect(store.items.count == 14)
        #expect(!store.hasOlder && !store.canLoadOlder)
    }

    @Test func bitcoinHistoryPagesIndependentlyOfOtherAssetsAndWallets() async throws {
        let ledger = PreviewStore(scenario: PreviewScenario.longHistory.instant())
        let setup = try await setup { _ in PreviewActivityService(store: ledger) }
        let bitcoin = AssetID.native(ChainID("bitcoin:mainnet"))
        let request = TransferRequest(walletID: setup.main.id, assetID: bitcoin, recipient: "recipient", amount: amount("0.01", 8))
        let first = await ledger.beginTransfer(request, fee: nil)
        let second = await ledger.beginTransfer(request, fee: nil)
        let dot = TransferRequest(walletID: setup.main.id, assetID: PreviewCatalog.dot.id, recipient: "recipient", amount: amount("1", 10))
        _ = await ledger.beginTransfer(dot, fee: nil)

        let store = ActivityStore(services: setup.services, assetID: bitcoin, pageSize: 1)
        await store.refresh(wallet: setup.main)
        #expect(store.items.map(\.assetID) == [bitcoin])
        #expect(store.canLoadOlder)
        await store.loadOlder()
        #expect(Set(store.items.map(\.id)) == [first.id, second.id])
        #expect(!store.hasOlder)

        await store.refresh(wallet: setup.savings)
        #expect(store.state == .loaded)
        #expect(store.items.isEmpty)
        #expect(!store.hasOlder)
    }

    @Test func aBitcoinIndexerOutagePreservesRowsAndCursorWhileUpdatingLocalTransfers() async throws {
        let bitcoin = AssetID.native(ChainID("bitcoin:mainnet"))
        func transfer(_ id: String, _ time: TimeInterval, _ status: ActivityStatus = .success) -> ActivityItem {
            ActivityItem(id: id, walletID: PreviewSampleData.mainWalletID, assetID: bitcoin, direction: .outgoing,
                         counterparty: nil, amount: amount("0.01", 8), fee: nil, timestamp: Date(timeIntervalSince1970: time),
                         status: status, hash: nil, explorerURL: nil)
        }
        let local = transfer("local", 100, .pending)
        let confirmed = transfer("local", 100, .success)
        let indexed = transfer("indexed", 80)
        let older = transfer("older", 60)
        let cursor = ActivityCursor(state: Data("btc-older".utf8))
        let service = Fix101Activity(newest: ActivityPage(items: [local, indexed], nextCursor: cursor),
                                     older: ActivityPage(items: [older]))
        let setup = try await setup { _ in service }
        let store = ActivityStore(services: setup.services, assetID: bitcoin)
        await store.refresh(wallet: setup.main)

        let outage = [bitcoin.chainID: "Indexer unavailable"]
        service.setNewest(ActivityPage(items: [confirmed], unavailable: outage))
        await store.refresh(wallet: setup.main)
        #expect(store.items == [confirmed, indexed])
        #expect(store.firstPageUnavailable == outage)
        #expect(store.canLoadOlder)
        await store.loadOlder()
        #expect(service.cursors == [nil, nil, cursor])
        #expect(store.items == [confirmed, indexed, older])

        let newest = transfer("newest", 120)
        service.setNewest(ActivityPage(items: [newest, confirmed], nextCursor: cursor))
        await store.refresh(wallet: setup.main)
        #expect(store.items == [newest, confirmed])
        #expect(store.firstPageUnavailable.isEmpty)
        #expect(store.canLoadOlder)

        service.setNewest(ActivityPage(items: [], unavailable: outage))
        await store.refresh(wallet: setup.savings)
        #expect(store.items.isEmpty)
        #expect(!store.hasOlder)
    }

    @Test func anOlderPageArrivingAfterARefreshIsDropped() async throws {
        var gate: OlderPageGate?
        let setup = try await setup { base in
            let made = OlderPageGate(base: base)
            gate = made
            return made
        }
        let older = try #require(gate)
        let store = ActivityStore(services: setup.services)
        await store.refresh(wallet: setup.main)
        let pending = Task { await store.loadOlder() }
        #expect(await waitUntil { older.waiting == 1 })
        #expect(store.olderState == .loading)
        #expect(!store.canLoadOlder)

        await store.refresh(wallet: setup.main)
        #expect(store.items.count == 100)
        #expect(store.olderState == .idle)
        older.release()
        await pending.value
        #expect(store.items.count == 100, "the page asked for before the refresh is dropped")
        #expect(store.olderState == .idle)
        #expect(store.canLoadOlder)
    }

    @Test func anOlderPageArrivingAfterAWalletSwitchIsDropped() async throws {
        var gate: OlderPageGate?
        let setup = try await setup { base in
            let made = OlderPageGate(base: base)
            gate = made
            return made
        }
        let older = try #require(gate)
        let store = ActivityStore(services: setup.services)
        await store.refresh(wallet: setup.main)
        let pending = Task { await store.loadOlder() }
        #expect(await waitUntil { older.waiting == 1 })

        await store.refresh(wallet: setup.savings)
        older.release()
        await pending.value
        #expect(store.walletID == setup.savings.id)
        #expect(store.items.count == 3)
        #expect(store.items.allSatisfy { $0.walletID == setup.savings.id })
        #expect(!store.hasOlder)
        #expect(store.olderState == .idle)
    }

    @Test func aSecondLoadOlderWhileOneIsOnItsWayIsIgnored() async throws {
        var gate: OlderPageGate?
        let setup = try await setup { base in
            let made = OlderPageGate(base: base)
            gate = made
            return made
        }
        let older = try #require(gate)
        let store = ActivityStore(services: setup.services)
        await store.refresh(wallet: setup.main)
        let first = Task { await store.loadOlder() }
        #expect(await waitUntil { older.waiting == 1 })
        await store.loadOlder()
        #expect(older.olderCalls == 1)
        older.release()
        await first.value
        #expect(store.items.count == 200)
        #expect(Set(store.items.map(\.id)).count == 200)
    }

    @Test func aFailedOlderPageCanBeLoadedAgain() async throws {
        var gate: OlderPageGate?
        let setup = try await setup { base in
            let made = OlderPageGate(base: base, holding: false)
            gate = made
            return made
        }
        let older = try #require(gate)
        let store = ActivityStore(services: setup.services)
        await store.refresh(wallet: setup.main)
        older.failNext(1)
        await store.loadOlder()
        #expect(store.olderState.errorMessage?.contains("did not answer") == true)
        #expect(store.items.count == 100)
        #expect(store.canLoadOlder, "the position is kept for another try")
        await store.loadOlder()
        #expect(store.olderState == .loaded)
        #expect(store.items.count == 200)
    }

    @Test func aLaterPageReplacesAnEntryItAlreadyListedAndReportsItsNetworks() async throws {
        let wallet = PreviewSampleData.mainWalletID
        let dot = PreviewCatalog.dot
        func item(_ id: String, _ seconds: TimeInterval, _ status: ActivityStatus) -> ActivityItem {
            ActivityItem(
                id: id, walletID: wallet, assetID: dot.id, direction: .outgoing, counterparty: nil,
                amount: amount("1", dot.decimals), fee: nil, timestamp: Date(timeIntervalSince1970: seconds),
                status: status, hash: nil, explorerURL: nil
            )
        }
        let cursor = ActivityCursor(state: Data("next".utf8))
        let kusama = PreviewCatalog.kusama.id, polkadot = PreviewCatalog.dot.chainID
        let scripted = ScriptedActivity([
            ActivityPage(items: [item("sent", 500, .pending), item("b", 400, .success)], unavailable: [kusama: "Kusama failed."], nextCursor: cursor),
            ActivityPage(items: [item("c", 300, .success), item("sent", 500, .success)], unavailable: [polkadot: "Polkadot failed."], nextCursor: cursor),
            ActivityPage(items: [item("d", 200, .success)])
        ])
        let setup = try await setup { _ in scripted }
        let store = ActivityStore(services: setup.services)
        await store.refresh(wallet: setup.main)
        #expect(store.pendingCount == 1)
        #expect(store.unavailable == [kusama: "Kusama failed."])
        await store.loadOlder()
        #expect(store.items.map(\.id) == ["sent", "b", "c"])
        #expect(store.items.first?.status == .success)
        #expect(store.pendingCount == 0)
        #expect(store.unavailable == [kusama: "Kusama failed.", polkadot: "Polkadot failed."])
        #expect(store.olderPageUnavailable.keys.sorted { $0.rawValue < $1.rawValue } == [polkadot])
        await store.loadOlder()
        #expect(store.items.map(\.id) == ["sent", "b", "c", "d"])
        #expect(store.unavailable == [kusama: "Kusama failed."], "a later page that worked clears the older failure")
        #expect(!store.hasOlder)
    }
}
