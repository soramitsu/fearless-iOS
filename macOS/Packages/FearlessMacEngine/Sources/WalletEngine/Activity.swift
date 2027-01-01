import Foundation
import WalletCore

struct MortalTransfer: Codable {
    /// Blocks in which the network accepts the payment, counted from `birth`. Every
    /// version has signed for this many, so the era's end never depends on a block time.
    static let period: UInt64 = 64
    let nonce: UInt32
    let birth: UInt64
    var nextHeight: UInt64?
    var exhausted: Bool?
}

/// The account that signed a payment and the one-time slot the payment uses.
/// Records of 1.0.1 and 1.0.2 have none.
struct SignedSlot: Codable, Equatable {
    /// The account as `transferAccount` spells it. It outlives the wallet, so a
    /// wallet deleted and imported again still finds its payments.
    var sender: String
    var evmNonce: UInt64? = nil
    var tonSequence: UInt32? = nil
    /// Unix seconds after which the network refuses the payment.
    var expires: UInt64? = nil
}

/// Keep ActivityItem's original JSON fields so pre-reconciliation records still decode.
/// Older builds read the file too: add only optional keys, which they skip.
struct LocalTransfer: Codable {
    var item: ActivityItem
    var mortality: MortalTransfer?
    var solanaValidity: SolanaBlockhashValidity?
    let bitcoinInputs: [BitcoinOutpoint]?
    var bitcoinBroadcast: Data?
    var slot: SignedSlot?
    /// What the user has read about this payment; nil in a record of 1.0.1 or 1.0.2.
    var told: HoldRule.Told?
    enum CodingKeys: String, CodingKey {
        case mortality, solanaValidity, polkaswap, bitcoinInputs, bitcoinBroadcast, slot, told
    }

    init(
        item: ActivityItem,
        mortality: MortalTransfer?,
        solanaValidity: SolanaBlockhashValidity? = nil,
        bitcoinInputs: [BitcoinOutpoint]? = nil,
        bitcoinBroadcast: Data? = nil,
        slot: SignedSlot? = nil,
        told: HoldRule.Told? = nil
    ) {
        self.item = item
        self.mortality = mortality
        self.solanaValidity = solanaValidity
        self.bitcoinInputs = bitcoinInputs
        self.bitcoinBroadcast = bitcoinBroadcast
        self.slot = slot
        self.told = told
    }

    /// Whether at most one of the two payments can ever land: both use the
    /// same EVM nonce or TON sequence number, or spend the same coin. Two wallets
    /// of one account can both have recorded one transaction, which is no rival of itself.
    func excludes(_ other: LocalTransfer) -> Bool {
        guard item.assetID.chainID == other.item.assetID.chainID, item.hash != other.item.hash else { return false }
        if let mine = bitcoinInputs, let theirs = other.bitcoinInputs { return !Set(mine).isDisjoint(with: theirs) }
        guard let slot, let rival = other.slot, HoldRule.sameAccount(slot.sender, rival.sender) else { return false }
        return (slot.evmNonce != nil && slot.evmNonce == rival.evmNonce)
            || (slot.tonSequence != nil && slot.tonSequence == rival.tonSequence)
    }

    init(from decoder: Decoder) throws {
        item = try ActivityItem(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if item.direction == .other, try fields.decodeIfPresent(Bool.self, forKey: .polkaswap) == true {
            item.direction = .swap
        }
        solanaValidity = try fields.decodeIfPresent(SolanaBlockhashValidity.self, forKey: .solanaValidity)
        mortality = try fields.decodeIfPresent(MortalTransfer.self, forKey: .mortality)
        bitcoinInputs = try fields.decodeIfPresent([BitcoinOutpoint].self, forKey: .bitcoinInputs)
        bitcoinBroadcast = try fields.decodeIfPresent(Data.self, forKey: .bitcoinBroadcast)
        // An unreadable mark must neither lose Activity nor release the account.
        slot = try? fields.decodeIfPresent(SignedSlot.self, forKey: .slot)
        told = fields.contains(.told) ? (try? fields.decode(HoldRule.Told.self, forKey: .told)) ?? .nothing : nil
    }

    func encode(to encoder: Encoder) throws {
        var stored = item
        var fields = encoder.container(keyedBy: CodingKeys.self)
        if item.direction == .swap {
            // Older Mac builds share this vault and understand the existing "other" direction.
            stored.direction = .other
            try fields.encode(true, forKey: .polkaswap)
        }
        try stored.encode(to: encoder)
        try fields.encodeIfPresent(solanaValidity, forKey: .solanaValidity)
        try fields.encodeIfPresent(mortality, forKey: .mortality)
        try fields.encodeIfPresent(bitcoinInputs, forKey: .bitcoinInputs)
        try fields.encodeIfPresent(bitcoinBroadcast, forKey: .bitcoinBroadcast)
        try fields.encodeIfPresent(slot, forKey: .slot)
        try fields.encodeIfPresent(told, forKey: .told)
    }
}

/// An earlier payment that stops the account, with the payments that compete for its slot.
struct HeldTransfer {
    let record: LocalTransfer
    /// The account; nil when neither the record nor a wallet on this Mac names it.
    let sender: String?
    let rivals: [LocalTransfer]
}

extension EngineStore {
    func localTransfers() throws -> [LocalTransfer] {
        try files.read([LocalTransfer].self, "activity.json") ?? []
    }

    /// The transfers sent from this Mac that a wallet's Activity lists: every
    /// one its own account sent on that network, whichever wallet signed it.
    /// Wallets that share an account (one phrase imported with two Substrate
    /// password rules shares its Ethereum account) list each other's sends
    /// there. A record keeps the wallet that signed it, which updates and
    /// reconciliation use. It also names the sending account, so a restored
    /// account sees its payments after the original wallet was deleted. The accounts
    /// are compared as the hold does, so every payment that stops one is listed. Records
    /// of 1.0.1 and 1.0.2 (except Solana's) resolve the signer from the wallet list.
    func localTransfers(shownIn id: WalletID) throws -> [LocalTransfer] {
        let records = try localTransfers()
        let wallets = try wallets()
        guard let viewer = wallets.first(where: { $0.id == id }) else { throw WalletError.walletNotFound }
        let signers = Dictionary(wallets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var accounts: [String: String?] = [:]
        func account(_ wallet: Wallet, on chainID: ChainID) -> String? {
            let key = wallet.id.description + "/" + chainID.rawValue
            if let known = accounts[key] { return known }
            let address = transferAccount(of: wallet, on: chainID)
            accounts[key] = .some(address)
            return address
        }
        // A transaction two wallets recorded (the same signed bytes) is listed once, as the viewer's own.
        let own = Set(records.filter { $0.item.walletID == id }.map(\.item.id))
        var listed = Set<String>()
        return records.filter { record in
            let item = record.item
            if item.walletID != id {
                let chainID = item.assetID.chainID
                guard !own.contains(item.id),
                      let sender = record.sender ?? signers[item.walletID].flatMap({ account($0, on: chainID) }),
                      let viewed = account(viewer, on: chainID), HoldRule.sameAccount(viewed, sender) else { return false }
            }
            return listed.insert(item.id).inserted
        }
    }

    func localActivity(_ id: WalletID) throws -> [ActivityItem] {
        try localTransfers(shownIn: id).map(\.item)
    }

    /// Returns the record it replaces if exactly these signed bytes were sent
    /// before with an unknown outcome: the same payment at the same slot and price.
    @discardableResult
    func record(
        _ item: ActivityItem,
        mortality: MortalTransfer? = nil,
        solanaValidity: SolanaBlockhashValidity? = nil,
        bitcoinInputs: [BitcoinOutpoint]? = nil,
        bitcoinBytes: Data? = nil,
        slot: SignedSlot? = nil,
        approvedGeneration: UInt64? = nil
    ) throws -> LocalTransfer? {
        if let approvedGeneration {
            try Task.checkCancellation()
            guard key != nil, generation == approvedGeneration else { throw WalletError.vaultLocked }
        }
        _ = try wallet(item.walletID)
        var all = try localTransfers()
        var encrypted: Data?
        if let bitcoinInputs, let bitcoinBytes {
            let reserved = Set(all.lazy.filter(\.reservesCoins).flatMap { $0.bitcoinInputs ?? [] })
            guard Set(bitcoinInputs).isDisjoint(with: reserved) else {
                throw WalletError.transferRejected("An input is reserved by a pending Bitcoin transfer. Review again.")
            }
            guard let journalKey = try bitcoinJournalKey(create: true) else {
                throw WalletError.storage("Unable to protect a pending Bitcoin transaction.")
            }
            encrypted = try seal(bitcoinBytes, key: journalKey, domain: Self.bitcoinBroadcastDomain(item))
        }
        let entry = LocalTransfer(
            item: item, mortality: mortality, solanaValidity: solanaValidity, bitcoinInputs: bitcoinInputs, bitcoinBroadcast: encrypted,
            slot: slot, told: .nothing
        )
        var repeated: LocalTransfer?
        if let index = all.firstIndex(where: { $0.item.walletID == item.walletID && $0.item.id == item.id }) {
            let previous = all.remove(at: index)
            guard previous.item.status == .failed || previous.told == .replaceable else {
                throw WalletError.transferRejected("This signed transaction is already in Activity.")
            }
            if previous.item.status != .failed { repeated = previous }
        }
        all.append(entry)
        try files.write(all, "activity.json")
        return repeated
    }

    private static func bitcoinBroadcastDomain(_ item: ActivityItem) -> String {
        "Fearless.bitcoin.broadcast.v1/" + item.walletID.description + "/" + item.id
    }

    func bitcoinBroadcastBytes(_ item: ActivityItem) throws -> Data? {
        _ = try wallet(item.walletID)
        guard let current = try localTransfers().first(where: {
            $0.item.id == item.id && $0.item.walletID == item.walletID && $0.item.status == .pending
        }), let sealed = current.bitcoinBroadcast else { return nil }
        guard let journalKey = try bitcoinJournalKey(create: false) else {
            throw WalletError.storage("The pending Bitcoin transaction key is missing.")
        }
        return try open(sealed, key: journalKey, domain: Self.bitcoinBroadcastDomain(current.item))
    }

    /// `repeated` is the record that these bytes had from an earlier submission.
    func discardUnsent(_ item: ActivityItem, repeated: LocalTransfer?) throws {
        var rows = try localTransfers()
        guard let index = rows.firstIndex(where: { $0.item == item }) else { return }
        if let repeated { rows[index] = repeated } else { rows.remove(at: index) }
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
        // The payment of an older version settles only now, so the user never heard of it.
        if status == .success, all[index].item.status == .pending, all[index].told == nil { all[index].told = .nothing }
        all[index].item.status = status
        if status != .pending { all[index].bitcoinBroadcast = nil }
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
    var block: Int64? = nil
    var inclusiveSignature: String? = nil
    var solana: SolanaHistoryPosition? = nil
    var iroha: IrohaPagePosition? = nil
    var sora: SoraHistoryPosition? = nil
    var soraBefore: SoraFeedPosition? = nil
    var soraAfter: SoraFeedPosition? = nil

    /// The position before every row at or older than `head`'s timestamp, so
    /// `head` is the first row after it. Rows that share a timestamp come from
    /// one block, which the indexer adds at once.
    static func through(_ head: HistoryBoundary) -> HistoryBoundary {
        HistoryBoundary(timestamp: head.timestamp == .max ? .max : head.timestamp + 1, id: "", block: head.block,
                        inclusiveSignature: head.inclusiveSignature, solana: head.solana, iroha: head.iroha?.before, sora: head.sora, soraAfter: head.soraBefore)
    }

    func precedes(_ other: HistoryBoundary) -> Bool {
        timestamp > other.timestamp || (timestamp == other.timestamp && id > other.id)
    }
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
    var warning: String? = nil
}

/// What an `ActivityCursor` holds for the engine: for every network that still
/// has rows to return, where its next page starts.
struct HistoryPosition: Codable, Equatable {
    struct Network: Codable, Equatable {
        let chain: ChainID
        /// After the oldest row the network returned, or, when none of its rows
        /// made a page yet, through its newest row then: rows the indexer adds
        /// later are newer than every page and wait for Refresh.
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
    func historyHTTPData(at url: URL, query: [URLQueryItem] = [], retryRateLimit: Bool = false) async throws -> Data {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw WalletError.unsupportedChain }
        components.queryItems = query.isEmpty ? nil : query
        // A continuation token is opaque. Preserve literal plus signs when
        // the server decodes the query as form data.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let requestURL = components.url else { throw WalletError.unsupportedChain }
        var request = URLRequest(url: requestURL, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Fearless Wallet", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 429, retryRateLimit {
            // SoraMetrics replenishes per-route quotas every minute. An abandoned Activity request can cancel the wait.
            let seconds = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 61
            if (0...61).contains(seconds) {
                try await Task.sleep(for: .seconds(seconds))
                return try await historyHTTPData(at: url, query: query)
            }
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw WalletError.network("The history indexer is unavailable.")
        }
        return data
    }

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

    /// Whether the engine can read the network's configured history feed.
    static func readsHistory(of chain: Catalog.Network) -> Bool {
        if chain.ecosystem == .bitcoin || chain.iroha != nil || chain.ton != nil { return true }
        guard let source = chain.history, let url = URL(string: source.url),
              url.scheme == "https", url.host != nil, !chain.assets.isEmpty else { return false }
        if chain.ecosystem == .solana { return source.type == "solana-rpc" }
        return ["subsquid", "subquery", "blockscout", "ledger", "sora"].contains(source.type)
    }

    /// The newest transfer rows of the account (or those of one extrinsic hash).
    func history(_ chain: Catalog.Network, wallet: WalletID, address: String, hash: String? = nil) async throws -> [ActivityItem] {
        try await historyRows(chain, wallet: wallet, address: address, hash: hash, after: nil, limit: 100).compactMap(\.item)
    }

    /// Up to `limit` rows older than `after`, and whether the indexer has more.
    private func historyBatch(
        _ chain: Catalog.Network, wallet: WalletID, address: String, assets: Set<AssetID>?, after: HistoryBoundary?, limit: Int
    ) async throws -> HistoryBatch {
        if let network = chain.ton {
            return try await tonNode(network).history(chain, wallet: wallet, address: address, assets: assets, after: after, limit: limit)
        }
        if let deployment = chain.iroha {
            guard assets?.contains(.native(chain.id)) != false else { return HistoryBatch(rows: [], hasMore: false) }
            return try await IrohaLedger(deployment: deployment, session: session)
                .history(wallet: wallet, address: address, after: after, limit: limit)
        }
        if chain.ecosystem == .solana {
            return try await solanaHistory(chain, wallet: wallet, address: address, assets: assets, after: after, limit: limit)
        }
        if chain.history?.type == "sora" {
            guard assets?.contains(.native(chain.id)) != false else { return HistoryBatch(rows: [], hasMore: false) }
            return try await soraActivityBatch(chain, wallet: wallet, address: address, after: after, limit: min(limit, 20))
        }
        // One row more than the page tells whether another page exists without an empty last request.
        let rows = try await historyRows(chain, wallet: wallet, address: address, hash: nil, assets: assets, after: after, limit: limit + 1)
        return HistoryBatch(rows: Array(rows.prefix(limit)), hasMore: rows.count > limit)
    }

    private func historyRows(
        _ chain: Catalog.Network,
        wallet: WalletID,
        address: String,
        hash: String?,
        assets: Set<AssetID>? = nil,
        after: HistoryBoundary?,
        limit: Int
    ) async throws -> [HistoryRow] {
        guard Self.readsHistory(of: chain), let source = chain.history, let url = URL(string: source.url),
              let native = chain.assets.first else {
            throw WalletError.network("The configured history indexer is unavailable.")
        }
        if let network = chain.ton {
            let page = try await tonNode(network)
                .history(chain, wallet: wallet, address: address, after: after, limit: limit)
            return page.rows.filter { hash == nil || $0.item?.hash == hash }
        }
        if let deployment = chain.iroha {
            let page = try await IrohaLedger(deployment: deployment, session: session)
                .history(wallet: wallet, address: address, after: after, limit: limit)
            return page.rows.filter { hash == nil || $0.item?.hash == hash }
        }
        if source.type == "sora" {
            guard assets?.contains(.native(chain.id)) != false else { return [] }
            if let hash {
                return try await soraHistoryByHash(hash, chain: chain, wallet: wallet, address: address)
            }
            return try await soraActivityBatch(chain, wallet: wallet, address: address, after: after, limit: limit).rows
        }
        if source.type == "subquery" {
            return try await subqueryHistoryRows(chain, url: url, wallet: wallet, address: address, hash: hash, after: after, limit: limit)
        }
        if source.type == "blockscout" || source.type == "ledger" {
            return try await evmHistoryRows(chain, source: source.type, url: url, wallet: wallet, address: address,
                                            assets: assets, after: after, limit: limit).filter { hash == nil || $0.item?.hash == hash }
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

    /// Whether only an indexer can settle the record: a Substrate payment without its era.
    private static func onlyIndexed(_ chain: ChainID, _ id: String, in records: [LocalTransfer]) -> Bool {
        (try? Catalog.chain(chain).prefix) != nil && records.first { $0.item.id == id }?.mortality == nil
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
            let pending = try await store.localTransfers(shownIn: walletID).filter { filter?.contains($0.item.assetID) != false }
            await reconcile(pending)
        }
        let localTransfers = try await store.localTransfers(shownIn: walletID).filter { filter?.contains($0.item.assetID) != false }
        let localItems = localTransfers.map(\.item)
        let chains = Catalog.networks.filter { chain in
            wallet.ecosystems.contains(chain.ecosystem) &&
                (filter?.contains(where: { $0.chainID == chain.id }) ?? true)
        }
        let localOnly = Set(chains.filter { !Self.readsHistory(of: $0) }.map(\.id))
        let requests: [(chain: Catalog.Network, after: HistoryBoundary?)]
        if let position {
            requests = Catalog.networks.compactMap { chain in
                position.networks.first { $0.chain == chain.id }.map { (chain, $0.after) }
            }
        } else {
            requests = chains.filter { !localOnly.contains($0.id) }.map { ($0, nil) }
        }
        let outcomes = await withTaskGroup(of: (ChainID, HistoryOutcome).self) { group in
            for request in requests {
                group.addTask {
                    do {
                        let batch: HistoryBatch
                        if request.chain.ecosystem == .bitcoin {
                            let descriptor = try await self.store.bitcoinDiscovery(of: walletID)
                            batch = try await self.bitcoin.history(
                                descriptor: descriptor, chain: request.chain,
                                wallet: walletID, after: request.after, limit: pageSize
                            )
                            guard try await self.store.bitcoinDiscovery(of: walletID) == descriptor else {
                                throw WalletError.walletNotFound
                            }
                        } else {
                            let address = try await self.store.address(of: walletID, on: request.chain.id)
                            batch = try await self.historyBatch(
                                request.chain, wallet: walletID, address: address, assets: filter, after: request.after, limit: pageSize
                            )
                        }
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
                if let warning = batch.warning { unavailable[request.chain.id] = warning }
                let used = merged.taken[request.chain.id] ?? 0
                if batch.hasMore || used < batch.rows.count {
                    // A network none of whose rows made the page keeps its first page's newest row
                    // as the limit, so a row it indexes later never follows older pages.
                    let after: HistoryBoundary? = used > 0 ? batch.rows[used - 1].key
                        : request.after ?? batch.rows.first.map { HistoryBoundary.through($0.key) }
                    networks.append(.init(chain: request.chain.id, after: after))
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

        // Every page holds the current record of each transfer sent from this Mac that the
        // wallet lists, and the newest copy replaces earlier ones: a record can turn final or
        // be added between pages, and a page that meets its indexer row must still deliver it.
        // That row is never listed on its own; a pending record takes the row's outcome.
        var items = localItems
        for row in merged.rows {
            guard let item = row.item, filter?.contains(item.assetID) != false else { continue }
            // A website's payment is recorded here as one contract interaction. TonAPI can split it up.
            if (try? Catalog.chain(item.assetID.chainID).ton) != nil, item.direction != .incoming,
               localItems.contains(where: { $0.assetID.chainID == item.assetID.chainID && $0.hash?.lowercased() == item.hash?.lowercased() }) { continue }
            guard let hash = item.hash, let index = localItems.indices.first(where: {
                (item.assetID.chainID == .solanaMainnet ? items[$0].hash == hash : items[$0].hash?.lowercased() == hash.lowercased()) &&
                    items[$0].assetID.chainID == item.assetID.chainID &&
                    (items[$0].assetID == item.assetID || (item.assetID.chainID == .solanaMainnet && items[$0].direction == .swap)) &&
                    (item.assetID.chainID == Catalog.bitcoinID ||
                     (item.assetID.chainID == .solanaMainnet && items[$0].direction == .swap) ||
                     (items[$0].direction == item.direction && items[$0].amount == item.amount))
            }) else {
                items.append(item)
                continue
            }
            // A TON sender row alone does not establish delivery. Reconciliation checks the trace.
            if (try? Catalog.chain(item.assetID.chainID).ton) != nil { continue }
            // A failed payment lets the account pay again without a word, so an
            // indexer's row is not enough. Reconciliation reads the network's final answer.
            guard item.status != .failed || Self.onlyIndexed(item.assetID.chainID, items[index].id, in: localTransfers) else { continue }
            guard items[index].status == .pending,
                  let resolved = try? await store.update(items[index], status: item.status, actualFee: item.fee) else { continue }
            items[index] = resolved
        }
        let next = try networks.isEmpty ? nil : HistoryPosition(wallet: walletID, filter: filter, networks: networks).cursor()
        return ActivityPage(items: items.sorted { $0.timestamp > $1.timestamp }, unavailable: unavailable, localOnly: localOnly, nextCursor: next)
    }
}
