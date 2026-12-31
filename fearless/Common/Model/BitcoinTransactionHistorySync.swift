import CryptoKit
import Foundation

final class BitcoinTransactionHistorySync {
    private let client: BitcoinIndexerClientProtocol

    init(client: BitcoinIndexerClientProtocol) {
        self.client = client
    }

    func historyWindow(
        address: String,
        network: BitcoinIndexerNetwork = .mainnet,
        baseURL: String? = nil,
        lastSeenTxid: String? = nil
    ) async throws -> BitcoinTransactionHistoryPage {
        let normalizedAddress = try normalizeHistoryAddress(address, network: network)
        var entries: [BitcoinTransactionHistoryEntry] = []
        var seenTxids = Set<String>()
        var seenCursors = Set<String>()
        var cursor = lastSeenTxid
        var nextLastSeenTxid: String?
        var pagesFetched = 0

        while pagesFetched < bitcoinHistoryMaxPages {
            let currentCursor = cursor
            if let currentCursor, !seenCursors.insert(currentCursor).inserted {
                break
            }

            let page = try await fetchHistoryPage(
                address: normalizedAddress,
                network: network,
                baseURL: baseURL,
                lastSeenTxid: currentCursor,
                mempool: false
            )
            pagesFetched += 1

            var newEntries = 0
            for entry in page.history.entries where seenTxids.insert(entry.txid).inserted {
                entries.append(entry)
                newEntries += 1
            }

            nextLastSeenTxid = page.history.nextLastSeenTxid

            guard
                page.confirmedCount >= bitcoinEsploraHistoryPageSize,
                let nextCursor = nextLastSeenTxid,
                nextCursor != currentCursor,
                newEntries > 0
            else {
                break
            }

            cursor = nextCursor
        }

        return BitcoinTransactionHistoryPage(
            address: normalizedAddress,
            network: network,
            entries: entries,
            nextLastSeenTxid: nextLastSeenTxid
        )
    }

    func history(
        address: String,
        network: BitcoinIndexerNetwork = .mainnet,
        baseURL: String? = nil,
        lastSeenTxid: String? = nil,
        mempool: Bool = false
    ) async throws -> BitcoinTransactionHistoryPage {
        let normalizedAddress = try normalizeHistoryAddress(address, network: network)
        return try await fetchHistoryPage(
            address: normalizedAddress,
            network: network,
            baseURL: baseURL,
            lastSeenTxid: lastSeenTxid,
            mempool: mempool
        ).history
    }

    private func fetchHistoryPage(
        address: String,
        network: BitcoinIndexerNetwork,
        baseURL: String?,
        lastSeenTxid: String?,
        mempool: Bool
    ) async throws -> BitcoinFetchedHistoryPage {
        let transactions = mempool ? try await client.transactions(
            address: address, network: network, baseURL: baseURL, lastSeenTxid: lastSeenTxid, mempool: true
        ) : try await rows(address: address, network: network, baseURL: baseURL, before: lastSeenTxid)
        let entries = transactions.compactMap { normalizeTransaction($0, address: address, owned: [address]) }
        let nextLastSeenTxid = transactions.reversed().compactMap { transaction in
            try? BitcoinIndexerRoutes.normalizeTxid(transaction.txid)
        }.first

        return BitcoinFetchedHistoryPage(
            history: BitcoinTransactionHistoryPage(
                address: address,
                network: network,
                entries: entries,
                nextLastSeenTxid: nextLastSeenTxid
            ),
            confirmedCount: transactions.filter(\.status.confirmed).count
        )
    }

    /// One page of an address's payments. mempool.space counts the pending ones in its limit of 50 for the first page, so a
    /// page that is full and shows few confirmed ones, or none, does not show where those end: the next ones are added.
    private func rows(
        address: String, network: BitcoinIndexerNetwork, baseURL: String?, before: String?
    ) async throws -> [BitcoinEsploraTransaction] {
        let rows = try await client.transactions(
            address: address, network: network, baseURL: baseURL, lastSeenTxid: before, mempool: false
        )
        let confirmed = rows.filter(\.status.confirmed)
        guard before == nil, rows.count >= bitcoinEsploraFirstPageMaximum,
              confirmed.count < bitcoinEsploraHistoryPageSize else { return rows }
        let next: [BitcoinEsploraTransaction]
        if let last = confirmed.last {
            next = try await client.transactions(
                address: address, network: network, baseURL: baseURL, lastSeenTxid: last.txid, mempool: false
            )
        } else {
            next = try await client.confirmedTransactions(address: address, network: network, baseURL: baseURL)
        }
        guard next.count <= bitcoinEsploraHistoryPageSize, next.allSatisfy(\.status.confirmed) else {
            throw BitcoinTransactionHistoryError.inconsistentPage
        }
        // A payment that was confirmed between the two answers is in both.
        let ids = Set(next.map(\.txid))
        return rows.filter { $0.status.confirmed || !ids.contains($0.txid) } + next
    }

    private func normalizeHistoryAddress(
        _ address: String,
        network: BitcoinIndexerNetwork
    ) throws -> String {
        do {
            return try BitcoinIndexerRoutes.normalizeAddress(address, network: network)
        } catch {
            throw BitcoinTransactionHistoryError.invalidAddress
        }
    }

    /// All wallet inputs and outputs count, even when this copy came from the change feed.
    /// A single-peer history row cannot represent a joint spend or multiple recipients.
    private func normalizeTransaction(
        _ transaction: BitcoinEsploraTransaction,
        address: String,
        owned: Set<String>
    ) -> BitcoinTransactionHistoryEntry? {
        guard let txid = try? BitcoinIndexerRoutes.normalizeTxid(transaction.txid) else { return nil }
        let inputs = transaction.vin.compactMap { $0.prevout?.parsedOutput() }
        let outputs = transaction.vout.compactMap { $0.parsedOutput() }
        guard !inputs.isEmpty, inputs.count == transaction.vin.count,
              outputs.count == transaction.vout.count,
              let sent = sum(inputs.filter { owned.contains($0.address) }),
              let received = sum(outputs.filter { owned.contains($0.address) }),
              let inputTotal = sum(inputs), let outputTotal = sum(outputs),
              inputTotal >= outputTotal else { return nil }

        let fee = inputTotal - outputTotal
        guard transaction.fee == nil || transaction.fee == fee else { return nil }
        let isOutgoing = sent > 0
        guard !isOutgoing || sent == inputTotal else { return nil }
        let amount = isOutgoing ? sent - received - fee : received
        guard amount > 0 else { return nil }
        let peers = Set((isOutgoing ? outputs : inputs).compactMap { item in
            item.valueSats > 0 && !owned.contains(item.address) ? item.address : nil
        })
        guard peers.count == 1, let counterparty = peers.first, !counterparty.isEmpty else { return nil }

        return BitcoinTransactionHistoryEntry(
            address: address,
            amountSats: amount,
            blockHash: transaction.status.blockHash ?? txid,
            blockHeight: transaction.status.blockHeight,
            confirmed: transaction.status.confirmed,
            feeSats: isOutgoing ? fee : 0,
            from: isOutgoing ? address : counterparty,
            outgoing: isOutgoing,
            timestamp: transaction.status.blockTime ?? 0,
            to: isOutgoing ? counterparty : address,
            txid: txid
        )
    }

    private func sum(_ outputs: [BitcoinParsedTransactionOutput]) -> Int64? {
        var total: Int64 = 0
        for output in outputs {
            guard output.valueSats <= BitcoinUtxoSelector.maxSatoshi - total else { return nil }
            total += output.valueSats
        }
        return total
    }

    /// One Esplora page per active address. Each address keeps its own position. Only the
    /// scope digest and positions are serialized, never the descriptor or its address list.
    func accountPage(
        _ request: BitcoinAccountHistoryRequest,
        cursor: String?,
        limit: Int,
        requireCurrent: () throws -> Void = {}
    ) async throws -> BitcoinTransactionHistoryPage {
        guard limit > 0 else { throw BitcoinTransactionHistoryError.invalidCursor }
        let primary = try normalizeHistoryAddress(request.address, network: request.network)
        let account = try BitcoinHistorySources(primary: primary, request: request)
        let feeds = account.feeds
        var positions = try account.positions(cursor: cursor)
        var known: [String: BitcoinEsploraTransaction] = [:]
        var queues: [ArraySlice<BitcoinEsploraTransaction>] = []
        var full = Set<Int>()
        for (index, source) in feeds.enumerated() {
            let position = positions[index]
            if position == "~" {
                queues.append([])
                continue
            }
            try Task.checkCancellation()
            try requireCurrent()
            let before = position.first == "c" ? String(position.dropFirst()) : nil
            let rows = try await rows(
                address: source, network: request.network, baseURL: request.baseURL, before: before
            )
            let page = try BitcoinAddressHistoryPage(rows: rows, before: before, position: position, known: &known)
            if page.hasMore { full.insert(index) }
            queues.append(page.items)
        }
        let page = try merge(queues: queues, full: full, positions: &positions, account: account, limit: limit)
        if let next = page.nextLastSeenTxid, next == cursor { throw BitcoinTransactionHistoryError.invalidCursor }
        try Task.checkCancellation()
        try requireCurrent()
        return page
    }

    private func merge(
        queues initial: [ArraySlice<BitcoinEsploraTransaction>],
        full: Set<Int>,
        positions: inout [String],
        account: BitcoinHistorySources,
        limit: Int
    ) throws -> BitcoinTransactionHistoryPage {
        var queues = initial
        let feeds = account.feeds
        var entries: [BitcoinTransactionHistoryEntry] = []
        while entries.count < limit,
              let next = queues.compactMap(\.first).max(by: { $0.historyHeight < $1.historyHeight }) {
            let heads = queues.indices.filter { queues[$0].first?.txid == next.txid }
            let touched = Set((next.vin.compactMap(\.prevout) + next.vout).compactMap(\.historyAddress))
            guard heads.allSatisfy({ touched.contains(feeds[$0]) }),
                  let owner = feeds.firstIndex(where: touched.contains) else {
                throw BitcoinTransactionHistoryError.inconsistentPage
            }
            for index in heads {
                queues[index].removeFirst()
                positions[index] = (next.status.confirmed ? "c" : "p") + next.txid
            }
            // Canonical owner also deduplicates same-block copies on different pages.
            if heads.contains(owner),
               let entry = normalizeTransaction(next, address: account.primary, owned: account.owned) {
                entries.append(entry)
            }
            // An unseen row from a drained full page could precede any other feed's head.
            if heads.contains(where: { queues[$0].isEmpty && full.contains($0) }) { break }
        }
        for index in queues.indices where queues[index].isEmpty && !full.contains(index) { positions[index] = "~" }
        let continuation = positions.allSatisfy { $0 == "~" } ? nil : account.prefix + positions.joined(separator: ":")
        return BitcoinTransactionHistoryPage(
            address: account.primary, network: account.network, entries: entries, nextLastSeenTxid: continuation
        )
    }
}

struct BitcoinAccountHistoryRequest {
    let address: String
    let network: BitcoinIndexerNetwork
    let baseURL: String?
    let discovery: BitcoinReceiveDiscoveryResult?
    let scope: String
}

private struct BitcoinHistorySources {
    let primary: String
    let network: BitcoinIndexerNetwork
    let feeds: [String]
    let owned: Set<String>
    let prefix: String

    init(primary: String, request: BitcoinAccountHistoryRequest) throws {
        self.primary = primary
        network = request.network
        var known: Set<String> = [primary]
        var active = [primary]
        for item in request.discovery?.addresses ?? [] {
            let source = try BitcoinIndexerRoutes.normalizeSourceAddress(item.address, network: request.network)
            known.insert(source)
            if item.used, !active.contains(source) { active.append(source) }
            guard active.count <= 101 else { throw BitcoinTransactionHistoryError.tooManyAddresses }
        }
        owned = known
        feeds = active
        let identity = [request.scope, request.network.defaultBaseURL.absoluteString, request.baseURL ?? ""] + active
        let digest = SHA256.hash(data: Data(identity.joined(separator: "|").utf8))
        prefix = "btc1:" + Data(digest).base64EncodedString() + ":"
    }

    func positions(cursor: String?) throws -> [String] {
        guard let cursor else { return Array(repeating: "-", count: feeds.count) }
        guard cursor.hasPrefix(prefix), cursor.utf8.count <= prefix.utf8.count + feeds.count * 66 else {
            throw BitcoinTransactionHistoryError.invalidCursor
        }
        let positions = String(cursor.dropFirst(prefix.count)).components(separatedBy: ":")
        guard positions.count == feeds.count, positions.allSatisfy({
            $0 == "-" || $0 == "~" || $0.range(of: "^[cp][0-9a-f]{64}$", options: .regularExpression) != nil
        }) else { throw BitcoinTransactionHistoryError.invalidCursor }
        return positions
    }
}

private struct BitcoinAddressHistoryPage {
    let hasMore: Bool
    let items: ArraySlice<BitcoinEsploraTransaction>

    init(
        rows: [BitcoinEsploraTransaction], before: String?, position: String,
        known: inout [String: BitcoinEsploraTransaction]
    ) throws {
        let confirmed = rows.filter(\.status.confirmed).count
        let largest = before == nil ? bitcoinEsploraFirstPageMaximum : bitcoinEsploraHistoryPageSize
        guard confirmed <= largest, rows.count - confirmed <= 50,
              before == nil || confirmed == rows.count else { throw BitcoinTransactionHistoryError.inconsistentPage }
        hasMore = confirmed >= bitcoinEsploraHistoryPageSize
        var seen = Set<String>()
        var height = Int64.max
        for row in rows {
            let id = try BitcoinIndexerRoutes.normalizeTxid(row.txid)
            let current = row.historyHeight
            guard id == row.txid, id != before, seen.insert(id).inserted,
                  current >= 0, current <= height, known[id] == nil || known[id] == row else {
                throw BitcoinTransactionHistoryError.inconsistentPage
            }
            known[id] = row
            height = current
        }
        // Esplora chain cursors must be confirmed. Reopen the first page for a partial
        // mempool page. A replaced or newly confirmed anchor needs a fresh first page.
        if position.first == "p" {
            let pending = String(position.dropFirst())
            guard let anchor = rows.firstIndex(where: { !$0.status.confirmed && $0.txid == pending }) else {
                throw BitcoinTransactionHistoryError.invalidCursor
            }
            items = rows.dropFirst(anchor + 1)
        } else {
            items = rows[...]
        }
    }
}

private extension BitcoinEsploraTransaction {
    var historyHeight: Int64 { status.confirmed ? (status.blockHeight ?? -1) : .max }
}

/// A full page: Blockstream's first page and every later page of both services hold this many confirmed payments.
private let bitcoinEsploraHistoryPageSize = 25
/// mempool.space puts this many payments on an address's first page, pending and confirmed together. Blockstream puts up
/// to 50 pending and 25 confirmed there.
private let bitcoinEsploraFirstPageMaximum = 50
private let bitcoinHistoryMaxPages = 12

private struct BitcoinFetchedHistoryPage {
    let history: BitcoinTransactionHistoryPage
    let confirmedCount: Int
}

struct BitcoinTransactionHistoryPage: Equatable {
    let address: String
    let network: BitcoinIndexerNetwork
    let entries: [BitcoinTransactionHistoryEntry]
    let nextLastSeenTxid: String?
}

struct BitcoinTransactionHistoryEntry: Equatable {
    let address: String
    let amountSats: Int64
    let blockHash: String
    let blockHeight: Int64?
    let confirmed: Bool
    let feeSats: Int64
    let from: String
    let outgoing: Bool
    let timestamp: Int64
    let to: String
    let txid: String
}

enum BitcoinTransactionHistoryError: Error, Equatable {
    case invalidAddress
    case invalidCursor
    case inconsistentPage
    case tooManyAddresses
}

private struct BitcoinParsedTransactionOutput {
    let address: String
    let valueSats: Int64
}

private extension BitcoinEsploraTransactionOutput {
    var historyAddress: String? {
        guard let address = scriptPubKeyAddress else { return nil }
        let lower = address.lowercased()
        return lower.hasPrefix("bc1") || lower.hasPrefix("tb1") ? lower : address
    }

    func parsedOutput() -> BitcoinParsedTransactionOutput? {
        guard let value, value >= 0, value <= BitcoinUtxoSelector.maxSatoshi,
              let address = historyAddress ?? (value == 0 ? "" : nil) else { return nil }
        return BitcoinParsedTransactionOutput(address: address, valueSats: value)
    }
}
