import Foundation
import Observation
import WalletCore

/// One line of the activity table with its asset and network resolved.
struct ActivityRow: Identifiable, Equatable {
    let item: ActivityItem
    let asset: Asset?
    let chain: Chain?

    var id: String { item.id }

    var typeName: String {
        switch item.direction {
        case .outgoing: return note ?? "Sent"
        case .incoming: return note ?? "Received"
        case .selfTransfer: return "To Self"
        case .swap: return item.title ?? "Swap"
        case .other: return item.title ?? "Other"
        }
    }

    /// What TON and Solana payments are when they are not plain transfers.
    private var note: String? { chain?.ecosystem == .ton || chain?.ecosystem == .solana ? item.title : nil }

    var typeSymbol: String {
        switch item.direction {
        case .outgoing: return "arrow.up.right"
        case .incoming: return "arrow.down.left"
        case .selfTransfer: return "arrow.triangle.2.circlepath"
        case .swap: return "arrow.left.arrow.right"
        case .other: return "sparkles"
        }
    }

    var statusName: String {
        switch item.status {
        case .pending: return "Pending"
        case .success: return "Confirmed"
        case .failed: return "Failed"
        }
    }

    var symbol: String {
        asset?.symbol ?? item.assetSymbol ?? PolkaswapAsset.builtIns.first { $0.assetID == item.assetID }?.symbol ?? "?"
    }

    // Sort keys.
    var sortDate: Date { item.timestamp }
    var sortType: String { typeName }
    var sortAsset: String { symbol.lowercased() + " " + (chain?.name.lowercased() ?? "") }
    var sortAmount: Decimal { item.amount.decimalValue }
    var sortCounterparty: String { item.counterparty?.lowercased() ?? "" }
    var sortStatus: String { statusName }

    func matches(_ query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return true }
        return symbol.lowercased().contains(needle)
            || (asset?.name.lowercased().contains(needle) ?? false)
            || (chain?.name.lowercased().contains(needle) ?? false)
            || (item.counterparty?.lowercased().contains(needle) ?? false)
            || (item.hash?.lowercased().contains(needle) ?? false)
            || (item.comment?.lowercased().contains(needle) ?? false)
            || typeName.lowercased().contains(needle)
            || statusName.lowercased().contains(needle)
    }
}

/// Which activity the table shows.
struct ActivityFilter: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case all = "All"
        case sent = "Sent"
        case received = "Received"
        case other = "Other"

        var id: String { rawValue }
    }

    var kind: Kind = .all
    var status: ActivityStatus?
    var search = ""
    var showTestnets = false

    func apply(to rows: [ActivityRow]) -> [ActivityRow] {
        rows.filter { row in
            if !showTestnets, row.chain?.isTestnet == true { return false }
            switch kind {
            case .all: break
            case .sent: if row.item.direction != .outgoing { return false }
            case .received: if row.item.direction != .incoming { return false }
            case .other: if ![.other, .selfTransfer, .swap].contains(row.item.direction) { return false }
            }
            if let status, row.item.status != status { return false }
            return row.matches(search)
        }
    }
}

/// The selected wallet's history, loaded a page at a time: the newest page on
/// refresh, older pages on request.
@MainActor
@Observable
final class ActivityStore {
    @ObservationIgnored private let services: WalletServices
    private let assetFilter: [AssetID]?
    @ObservationIgnored let pageSize: Int

    /// Every loaded entry, newest first, each id once.
    private(set) var items: [ActivityItem] = []
    /// The newest page: `.loading` during a refresh.
    private(set) var state: LoadState = .idle
    /// Older pages: `.loading` while one is on its way, `.failed` when the
    /// last one failed (Load Older tries it again), `.loaded` after one arrived.
    private(set) var olderState: LoadState = .idle
    private(set) var walletID: WalletID?
    /// Networks whose newest history could not be loaded (Refresh retries them).
    private(set) var firstPageUnavailable: [ChainID: String] = [:]
    /// Networks whose older history failed on the last older page (Load Older retries them).
    private(set) var olderPageUnavailable: [ChainID: String] = [:]
    /// Networks without a history feed: their entries are only the transfers
    /// sent from this Mac, and Refresh would not change that.
    private(set) var localOnly: Set<ChainID> = []
    private var nextCursor: ActivityCursor?
    @ObservationIgnored private var generation = 0

    init(services: WalletServices, assetID: AssetID? = nil, pageSize: Int = ActivityPage.defaultLimit) {
        self.services = services
        assetFilter = assetID.map { [$0] }
        self.pageSize = pageSize
    }

    /// Networks whose history could not be loaded, with the reason.
    var unavailable: [ChainID: String] {
        firstPageUnavailable.merging(olderPageUnavailable) { first, _ in first }
    }

    /// True while some network has entries older than the loaded ones.
    var hasOlder: Bool { nextCursor != nil }

    /// A refresh that failed keeps the entries loaded before it and their
    /// cursor, so older pages still load after it.
    var canLoadOlder: Bool {
        hasOlder && !state.isLoading && !olderState.isLoading
    }

    /// Why the last refresh failed, while the entries loaded before it stay
    /// on screen; nil when it worked or nothing is loaded (the empty table
    /// says why).
    var refreshFailure: String? {
        items.isEmpty ? nil : state.errorMessage
    }

    func reset() {
        generation += 1
        items = []
        firstPageUnavailable = [:]
        olderPageUnavailable = [:]
        localOnly = []
        nextCursor = nil
        state = .idle
        olderState = .idle
        walletID = nil
    }

    /// Loads the newest page again. Older pages still on their way are
    /// dropped. The pages loaded before stay, with their cursor, until the new
    /// page replaces them, so a refresh that fails leaves Load Older working.
    func refresh(wallet: Wallet) async {
        generation += 1
        let current = generation
        if walletID != wallet.id {
            items = []
            firstPageUnavailable = [:]
            olderPageUnavailable = [:]
            localOnly = []
            nextCursor = nil
            walletID = wallet.id
        }
        olderState = .idle
        state = .loading
        do {
            let page = try await services.activity.activity(of: wallet.id, assets: assetFilter, before: nil, limit: pageSize)
            guard current == generation else { return }
            if let asset = assetFilter?.first, page.unavailable[asset.chainID] != nil {
                // Only local transfers came back. Update them while keeping the
                // last indexed rows and the cursor that continues those rows.
                items = Self.merge(page.items, into: items)
            } else {
                // A partial refresh replaces the healthy networks only. Local
                // transfers can still update rows on an unavailable network.
                let retained = items.filter { page.unavailable[$0.assetID.chainID] != nil }
                items = Self.merge(page.items, into: retained)
                nextCursor = page.nextCursor
            }
            firstPageUnavailable = page.unavailable
            olderPageUnavailable = [:]
            localOnly = page.localOnly
            state = .loaded
        } catch {
            guard current == generation else { return }
            state = .failed(ErrorText.message(for: error))
        }
    }

    /// Appends the next older page. Does nothing while a page is loading or
    /// when everything is loaded.
    func loadOlder() async {
        guard canLoadOlder, let cursor = nextCursor, let walletID else { return }
        let current = generation
        olderState = .loading
        do {
            let page = try await services.activity.activity(of: walletID, assets: assetFilter, before: cursor, limit: pageSize)
            guard current == generation else { return }
            items = Self.merge(page.items, into: items)
            olderPageUnavailable = page.unavailable
            nextCursor = page.nextCursor
            olderState = .loaded
        } catch {
            guard current == generation else { return }
            olderState = .failed(ErrorText.message(for: error))
        }
    }

    /// Adds a page to the loaded entries. An entry with an id already loaded
    /// replaces it (every page carries the current record of each transfer
    /// sent from this Mac, so a pending one that turned final is updated).
    private static func merge(_ page: [ActivityItem], into loaded: [ActivityItem]) -> [ActivityItem] {
        var merged = loaded
        var positions = Dictionary(merged.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in page {
            if let position = positions[item.id] {
                merged[position] = item
            } else {
                positions[item.id] = merged.count
                merged.append(item)
            }
        }
        return merged.sorted { $0.timestamp > $1.timestamp }
    }

    /// The oldest loaded entry's time.
    var oldestLoaded: Date? {
        items.last?.timestamp
    }

    func rows(assets: [Asset], chains: [Chain]) -> [ActivityRow] {
        let assetByID = Dictionary(assets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let chainByID = Dictionary(chains.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return items.map { ActivityRow(item: $0, asset: assetByID[$0.assetID], chain: chainByID[$0.assetID.chainID]) }
    }

    func pendingCount(chains: [Chain], showTestnets: Bool) -> Int {
        guard !showTestnets else { return pendingCount }
        let hidden = Set(chains.filter(\.isTestnet).map(\.id))
        return items.filter { $0.status == .pending && !hidden.contains($0.assetID.chainID) }.count
    }

    var pendingCount: Int {
        items.filter { $0.status == .pending }.count
    }
}
