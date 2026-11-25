import Foundation
import WalletCore

struct MortalTransfer: Codable {
    let nonce: UInt32
    let birth: UInt64
    var nextHeight: UInt64?
    var exhausted: Bool?
}

/// Keep ActivityItem's original JSON fields so pre-reconciliation records still decode.
struct LocalTransfer: Codable {
    var item: ActivityItem
    var mortality: MortalTransfer?
    enum CodingKeys: String, CodingKey { case mortality }

    init(item: ActivityItem, mortality: MortalTransfer?) {
        self.item = item
        self.mortality = mortality
    }

    init(from decoder: Decoder) throws {
        item = try ActivityItem(from: decoder)
        mortality = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(MortalTransfer.self, forKey: .mortality)
    }

    func encode(to encoder: Encoder) throws {
        try item.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(mortality, forKey: .mortality)
    }
}

extension EngineStore {
    func localTransfers() throws -> [LocalTransfer] {
        try files.read([LocalTransfer].self, "activity.json") ?? []
    }

    func localActivity(_ id: WalletID) throws -> [ActivityItem] {
        try localTransfers().map(\.item).filter { $0.walletID == id }
    }

    func record(_ item: ActivityItem, mortality: MortalTransfer? = nil) throws {
        _ = try wallet(item.walletID)
        var all = try localTransfers()
        let entry = LocalTransfer(item: item, mortality: mortality)
        if let index = all.firstIndex(where: { $0.item.walletID == item.walletID && $0.item.id == item.id }) {
            guard all[index].item.status == .failed else {
                throw WalletError.transferRejected("This signed transaction is already in Activity.")
            }
            all[index] = entry
        } else {
            all.append(entry)
        }
        try files.write(all, "activity.json")
    }

    func discardUnsent(_ item: ActivityItem) throws {
        var rows = try localTransfers()
        guard let index = rows.firstIndex(where: { $0.item == item }) else { return }
        rows.remove(at: index)
        try files.write(rows, "activity.json")
    }

    @discardableResult
    func update(
        _ item: ActivityItem,
        status: ActivityStatus,
        actualFee: TokenAmount? = nil,
        scanned: MortalTransfer? = nil
    ) throws -> ActivityItem? {
        var all = try localTransfers()
        guard let index = all.firstIndex(where: { $0.item.id == item.id && $0.item.walletID == item.walletID }) else { return nil }
        guard all[index].item.status == .pending || status == .failed else { return all[index].item }
        all[index].item.status = status
        if let actualFee {
            all[index].item.fee = actualFee
        }
        if let scanned {
            guard (scanned.nextHeight ?? 0) >= (all[index].mortality?.nextHeight ?? 0) else { return all[index].item }
            all[index].mortality = scanned
            if scanned.exhausted == true {
                all[index].item.title = "Mortal era expired. Final outcome unknown."
            }
        }
        try files.write(all, "activity.json")
        return all[index].item
    }
}

/// Keyset position in one network's indexer rows, which are ordered by
/// timestamp, then id, both descending. The next request starts after it.
struct HistoryBoundary: Codable, Hashable, Sendable {
    let timestamp: Int64
    let id: String
}

/// One indexer row: its position and the item it maps to (nil when the row is
/// not a transfer of this account; it still moves the position).
struct HistoryRow: Sendable {
    let key: HistoryBoundary
    let item: ActivityItem?
}

/// A network's rows for one page, newest first, and whether it has older ones.
struct HistoryBatch: Sendable {
    let rows: [HistoryRow]
    let hasMore: Bool
}

/// What an `ActivityCursor` holds for the engine: for every network that still
/// has rows to return, the oldest row returned so far.
struct HistoryPosition: Codable, Equatable {
    struct Network: Codable, Equatable {
        let chain: ChainID
        /// Nil while the network has not returned a row yet: it starts at its newest.
        let after: HistoryBoundary?
    }

    static let currentVersion = 1
    var version = Self.currentVersion
    let wallet: WalletID
    /// The asset filter the cursor belongs to, sorted; nil for every asset.
    let assets: [String]?
    let networks: [Network]

    init(wallet: WalletID, filter: Set<AssetID>?, networks: [Network]) {
        self.wallet = wallet
        assets = Self.key(filter)
        self.networks = networks
    }

    init(cursor: ActivityCursor, wallet: WalletID, filter: Set<AssetID>?) throws {
        guard let decoded = try? JSONDecoder().decode(Self.self, from: cursor.state), decoded.version == Self.currentVersion,
              decoded.wallet == wallet, decoded.assets == Self.key(filter) else {
            throw WalletError.unknown("This Activity page belongs to another view. Refresh Activity.")
        }
        self = decoded
    }

    func cursor() throws -> ActivityCursor {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try ActivityCursor(state: encoder.encode(self))
    }

    private static func key(_ filter: Set<AssetID>?) -> [String]? {
        filter.map { $0.map(\.description).sorted() }
    }
}

extension NetworkServices: ActivityServicing {
    /// Largest page the engine asks an indexer for.
    static let historyPageMaximum = 500

    private struct HistoryResponse: Decodable {
        struct Page: Decodable { let historyElements: [Row] }
        struct Row: Decodable {
            struct Transfer: Decodable {
                let from, to, amount: String
                let fee: String?
            }

            let id: String
            let success: Bool
            let timestamp: Int64
            let extrinsicHash: String?
            let transfer: Transfer?
        }

        let data: Page?
    }

    private enum HistoryOutcome: Sendable {
        case rows(HistoryBatch)
        case failed(String)
    }

    /// The newest transfer rows of the account (or those of one extrinsic hash).
    func history(_ chain: Catalog.Network, wallet: WalletID, address: String, hash: String? = nil) async throws -> [ActivityItem] {
        try await historyRows(chain, wallet: wallet, address: address, hash: hash, after: nil, limit: 100).compactMap(\.item)
    }

    /// Up to `limit` rows older than `after`, and whether the indexer has more.
    func historyBatch(_ chain: Catalog.Network, wallet: WalletID, address: String, after: HistoryBoundary?, limit: Int) async throws -> HistoryBatch {
        // One row more than the page tells whether another page exists without an empty last request.
        let rows = try await historyRows(chain, wallet: wallet, address: address, hash: nil, after: after, limit: limit + 1)
        return HistoryBatch(rows: Array(rows.prefix(limit)), hasMore: rows.count > limit)
    }

    private func historyRows(
        _ chain: Catalog.Network,
        wallet: WalletID,
        address: String,
        hash: String?,
        after: HistoryBoundary?,
        limit: Int
    ) async throws -> [HistoryRow] {
        guard let source = chain.history else { throw WalletError.network("No history indexer is configured.") }
        guard source.type != "oklink" else { throw WalletError.network("The history indexer requires an API key.") }
        guard source.type == "subsquid", let url = URL(string: source.url), let native = chain.assets.first else {
            throw WalletError.network("The configured history indexer is unavailable.")
        }
        var variables: [String: Any] = ["account": address, "limit": limit]
        var declarations = "$account: String!, $limit: Int!"
        var condition = "address_eq:$account, transfer_isNull:false"
        if let hash {
            variables["hash"] = hash
            declarations += ", $hash: String!"
            condition += ", extrinsicHash_eq:$hash"
        }
        condition = "{" + condition + "}"
        if let after {
            // Keyset paging: rows with equal timestamps continue by id, so none is repeated or skipped.
            variables["before"] = after.timestamp
            variables["beforeID"] = after.id
            declarations += ", $before: Int!, $beforeID: String!"
            condition = "{AND:[\(condition), {OR:[{timestamp_lt:$before}, {timestamp_eq:$before, id_lt:$beforeID}]}]}"
        }
        let query = """
        query WalletHistory(\(declarations)) {
          historyElements(where:\(condition), orderBy:[timestamp_DESC, id_DESC], limit:$limit) {
            id timestamp extrinsicHash success transfer { from to amount fee }
          }
        }
        """
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let page = try JSONDecoder().decode(HistoryResponse.self, from: data).data else {
            throw WalletError.network("The history indexer is unavailable.")
        }
        return page.historyElements.map { row in
            HistoryRow(key: HistoryBoundary(timestamp: row.timestamp, id: row.id), item: {
                guard let tx = row.transfer, let amount = TokenAmount(units: tx.amount, decimals: native.decimals),
                      tx.from == address || tx.to == address else { return nil }
                let outgoing = tx.from == address, hash = row.extrinsicHash
                return ActivityItem(
                    id: chain.id.rawValue + "/" + row.id,
                    walletID: wallet,
                    assetID: .native(chain.id),
                    direction: outgoing && tx.to == address ? .selfTransfer : outgoing ? .outgoing : .incoming,
                    counterparty: outgoing ? tx.to : tx.from,
                    amount: amount,
                    fee: tx.fee.flatMap { TokenAmount(units: $0, decimals: native.decimals) },
                    timestamp: Date(timeIntervalSince1970: Double(row.timestamp)),
                    status: row.success ? .success : .failed,
                    hash: hash,
                    explorerURL: hash.flatMap { chain.explorer?.transactionURL(hash: $0) }
                )
            }())
        }
    }

    /// Cuts one page out of the networks' batches (given in catalog order).
    /// Rows older than the oldest row of a network that has more could be
    /// preceded by that network's next page, so they wait for a later page.
    /// Returns the page's rows, newest first, and how many rows of each
    /// network it used; those always form the start of that network's batch.
    static func mergeHistory(_ batches: [(chain: ChainID, batch: HistoryBatch)], limit: Int) -> (rows: [HistoryRow], taken: [ChainID: Int]) {
        let cut = batches.filter(\.batch.hasMore).compactMap(\.batch.rows.last?.key.timestamp).max()
        let eligible = batches.map { entry in
            Array(entry.batch.rows.prefix { row in cut.map { row.key.timestamp >= $0 } ?? true })
        }
        var taken = [Int](repeating: 0, count: batches.count)
        var rows: [HistoryRow] = []
        while rows.count < limit {
            var newest: Int?
            for index in eligible.indices where taken[index] < eligible[index].count {
                // Equal timestamps keep catalog order; each network keeps the indexer's own order.
                if let best = newest, eligible[best][taken[best]].key.timestamp >= eligible[index][taken[index]].key.timestamp { continue }
                newest = index
            }
            guard let index = newest else { break }
            rows.append(eligible[index][taken[index]])
            taken[index] += 1
        }
        var used: [ChainID: Int] = [:]
        for (index, entry) in batches.enumerated() {
            used[entry.chain] = taken[index]
        }
        return (rows, used)
    }

    func activity(of walletID: WalletID, assets: [AssetID]?, before cursor: ActivityCursor?, limit: Int) async throws -> ActivityPage {
        let wallet = try await store.wallet(walletID)
        let filter = assets.map(Set.init)
        let pageSize = min(max(limit, 1), Self.historyPageMaximum)
        let position = try cursor.map { try HistoryPosition(cursor: $0, wallet: walletID, filter: filter) }
        let firstPage = position == nil
        if firstPage {
            let pending = try await store.localTransfers().filter { $0.item.walletID == walletID && filter?.contains($0.item.assetID) != false }
            await reconcile(pending)
        }
        let localItems = try await store.localActivity(walletID).filter { filter?.contains($0.assetID) != false }
        let requests: [(chain: Catalog.Network, after: HistoryBoundary?)]
        if let position {
            requests = Catalog.networks.compactMap { chain in
                position.networks.first { $0.chain == chain.id }.map { (chain, $0.after) }
            }
        } else {
            requests = Catalog.networks.filter { chain in
                wallet.ecosystems.contains(chain.prefix == nil ? .evm : .substrate) &&
                    (filter?.contains(where: { $0.chainID == chain.id }) ?? true)
            }.map { ($0, nil) }
        }
        let outcomes = await withTaskGroup(of: (ChainID, HistoryOutcome).self) { group in
            for request in requests {
                group.addTask {
                    do {
                        let address = try await self.store.address(of: walletID, on: request.chain.id)
                        let batch = try await self.historyBatch(
                            request.chain, wallet: walletID, address: address, after: request.after, limit: pageSize
                        )
                        return (request.chain.id, .rows(batch))
                    } catch {
                        return (request.chain.id, .failed((error as? WalletError)?.localizedDescription ?? "History indexer unavailable."))
                    }
                }
            }
            var outcomes: [ChainID: HistoryOutcome] = [:]
            for await(chain, outcome) in group {
                outcomes[chain] = outcome
            }
            return outcomes
        }
        let batches = requests.compactMap { request -> (chain: ChainID, batch: HistoryBatch)? in
            guard case let .rows(batch)? = outcomes[request.chain.id] else { return nil }
            return (request.chain.id, batch)
        }
        let merged = Self.mergeHistory(batches, limit: pageSize)

        var unavailable: [ChainID: String] = [:]
        var networks: [HistoryPosition.Network] = []
        for request in requests {
            switch outcomes[request.chain.id] {
            case let .rows(batch)?:
                let used = merged.taken[request.chain.id] ?? 0
                if batch.hasMore || used < batch.rows.count {
                    networks.append(.init(chain: request.chain.id, after: used > 0 ? batch.rows[used - 1].key : request.after))
                }
            case let .failed(reason)?:
                unavailable[request.chain.id] = reason
                // A later page retries the network from where it stopped; Refresh retries a first page.
                if !firstPage {
                    networks.append(.init(chain: request.chain.id, after: request.after))
                }
            case nil:
                break
            }
        }

        // Transfers sent from this Mac belong to the first page. An indexer row of one of
        // them (on any page) resolves it when pending and is never listed twice.
        var locals = localItems
        var items = firstPage ? localItems : []
        for row in merged.rows {
            guard let item = row.item, filter?.contains(item.assetID) != false else { continue }
            guard let hash = item.hash, let index = locals.firstIndex(where: {
                $0.hash?.lowercased() == hash.lowercased() && $0.assetID == item.assetID && $0.direction == item.direction &&
                    $0.amount == item.amount
            }) else {
                items.append(item)
                continue
            }
            guard locals[index].status == .pending,
                  let resolved = try? await store.update(locals[index], status: item.status, actualFee: item.fee) else { continue }
            locals[index] = resolved
            if let listed = items.firstIndex(where: { $0.id == resolved.id }) {
                items[listed] = resolved
            } else {
                items.append(resolved)
            }
        }
        let next = try networks.isEmpty ? nil : HistoryPosition(wallet: walletID, filter: filter, networks: networks).cursor()
        return ActivityPage(items: items.sorted { $0.timestamp > $1.timestamp }, unavailable: unavailable, nextCursor: next)
    }
}
