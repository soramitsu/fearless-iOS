import Foundation
import WalletCore

extension BitcoinNetworkService {
    func history(
        descriptor: BitcoinDiscovery,
        chain: Catalog.Network,
        wallet: WalletID,
        after: HistoryBoundary?,
        limit: Int
    ) async throws -> HistoryBatch {
        let scan = try await scan(descriptor)
        let owned = Set(scan.all.map(\.address))
        let used = scan.used
        let indexer = self.indexer
        var transactions: [String: RankedTransaction] = [:]
        for offset in stride(from: 0, to: used.count, by: 5) {
            let batch = try await withThrowingTaskGroup(of: [RankedTransaction].self) { group in
                for address in used[offset ..< min(offset + 5, used.count)] {
                    group.addTask {
                        try await self.history(at: address, indexer: indexer, after: after, limit: limit)
                    }
                }
                var result: [RankedTransaction] = []
                for try await page in group { result.append(contentsOf: page) }
                return result
            }

            for transaction in batch {
                let id = transaction.key.id
                if transactions[id]?.transaction.status.confirmed != true { transactions[id] = transaction }
            }
        }
        let now = Date()
        let rows = try transactions.values.map { entry -> HistoryRow in
            let item = try Self.activity(from: entry, owned: owned, wallet: wallet, chain: chain, now: now)
            return HistoryRow(key: entry.key, item: item)
        }.sorted { Self.isBefore($1.key, $0.key) }
        return HistoryBatch(rows: Array(rows.prefix(limit)), hasMore: rows.count > limit)
    }

    private struct RankedTransaction: Sendable {
        let transaction: BitcoinEsploraTransaction
        let key: HistoryBoundary
        let blockTime: Int64?
    }

    private static let pendingTimestamp = Int64.max - 1

    private static func isBefore(_ key: HistoryBoundary, _ after: HistoryBoundary?) -> Bool {
        guard let after else { return true }
        return key.timestamp < after.timestamp || (key.timestamp == after.timestamp && key.id < after.id)
    }

    private func rank(_ transaction: BitcoinEsploraTransaction) async throws -> RankedTransaction {
        let id = try BitcoinIndexerRoutes.normalizeTxid(transaction.txid)
        guard transaction.status.confirmed else {
            return RankedTransaction(
                transaction: transaction, key: .init(timestamp: Self.pendingTimestamp, id: id), blockTime: nil
            )
        }
        guard let stamp = transaction.status.blockTime, stamp > 0, stamp <= Int64(UInt32.max),
              let hash = transaction.status.blockHash, let height = transaction.status.blockHeight, height >= 0 else {
            throw WalletError.network("Bitcoin indexer reported invalid block data.")
        }
        // Esplora pages by block height. Median time is monotonic in that order,
        // while header time can move backwards. Display the original block time.
        let median = try await medianBlockTime(hash, height: height)
        return RankedTransaction(transaction: transaction, key: .init(timestamp: median, id: id), blockTime: stamp)
    }

    private func history(
        at source: BitcoinScan.Address,
        indexer: BitcoinIndexer,
        after: HistoryBoundary?,
        limit: Int
    ) async throws -> [RankedTransaction] {
        var rows: [RankedTransaction] = []
        if source.stats.mempoolStats.txCount > 0, (after?.timestamp ?? .max) >= Self.pendingTimestamp {
            for transaction in try await indexer.transactions(source.address, after: nil, mempool: true)
                where !transaction.status.confirmed {
                let entry = try await rank(transaction)
                if Self.isBefore(entry.key, after) { rows.append(entry) }
            }
        }
        guard source.stats.chainStats.txCount > 0 else { return rows }

        var cursor: String?
        var seen = Set<String>()
        var count = 0
        var cutoff: Int64?
        while true {
            let page = try await indexer.transactions(source.address, after: cursor, mempool: false)
            var tail: HistoryBoundary?
            for transaction in page {
                let entry = try await rank(transaction)
                let key = entry.key
                guard transaction.status.confirmed, seen.insert(key.id).inserted,
                      tail.map({ key.timestamp <= $0.timestamp }) != false else {
                    throw WalletError.network("Bitcoin indexer returned an inconsistent history page.")
                }
                tail = key
                if Self.isBefore(key, after) {
                    count += 1
                    if count == limit + 1 { cutoff = key.timestamp }
                    rows.append(entry)
                }
            }
            // Services differ in how many rows they put on a page, and may change it.
            guard let tail, page.count >= 25 || seen.count < source.stats.chainStats.txCount else { return rows }
            // Finish reading transactions sharing the last included median time.
            if let cutoff, tail.timestamp < cutoff { return rows }
            cursor = tail.id
        }
    }

    private static func activity(
        from entry: RankedTransaction,
        owned: Set<String>,
        wallet: WalletID,
        chain: Catalog.Network,
        now: Date
    ) throws -> ActivityItem? {
        let transaction = entry.transaction
        let key = entry.key
        let inputs = transaction.vin.compactMap(\.prevout)
        let outputs = transaction.vout
        let sent = try sum(inputs.filter { $0.scriptPubKeyAddress.map(owned.contains) == true }.compactMap(\.value))
        let received = try sum(outputs.filter { $0.scriptPubKeyAddress.map(owned.contains) == true }.compactMap(\.value))
        guard sent > 0 || received > 0 else { return nil }
        let fee = transaction.fee ?? 0
        guard fee >= 0, fee <= BitcoinUtxoSelector.maxSatoshi else {
            throw WalletError.network("Bitcoin indexer reported an invalid fee.")
        }
        let outsideInputs = inputs.filter { $0.scriptPubKeyAddress.map(owned.contains) != true }
        let outsideOutputs = outputs.filter { $0.scriptPubKeyAddress.map(owned.contains) != true && ($0.value ?? 0) > 0 }
        let direction: ActivityDirection
        let value: Int64
        let counterparty: String?
        if sent == 0 {
            direction = .incoming
            value = received
            counterparty = outsideInputs.first?.scriptPubKeyAddress
        } else if outsideInputs.isEmpty, outsideOutputs.isEmpty {
            direction = .selfTransfer
            value = received
            counterparty = outputs.first?.scriptPubKeyAddress
        } else if sent > received {
            direction = .outgoing
            value = max(0, sent - received - (outsideInputs.isEmpty ? fee : 0))
            counterparty = outsideOutputs.first?.scriptPubKeyAddress
        } else {
            direction = .incoming
            value = received - sent
            counterparty = outsideInputs.first?.scriptPubKeyAddress
        }

        return try ActivityItem(
            id: chain.id.rawValue + "/" + key.id,
            walletID: wallet,
            assetID: Self.assetID,
            direction: direction,
            counterparty: counterparty,
            amount: amount(value),
            fee: sent > 0 && outsideInputs.isEmpty ? transaction.fee.map(amount) : nil,
            timestamp: entry.blockTime.map { Date(timeIntervalSince1970: Double($0)) } ?? now,
            status: transaction.status.confirmed ? .success : .pending,
            hash: key.id,
            explorerURL: chain.explorer?.transactionURL(hash: key.id)
        )
    }
}
