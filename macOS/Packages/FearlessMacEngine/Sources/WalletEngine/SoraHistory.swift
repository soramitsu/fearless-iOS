import Foundation
import WalletCore

/// A stable offset on one immutable provider page, including the first page anchored above its newest block.
struct SoraHistoryPosition: Codable, Hashable, Sendable {
    let before: String
    let offset: Int
}

private struct SoraHistoryPage: Decodable {
    struct Transfer: Decodable {
        let block: Int64
        let hash, extrinsic_id, time, from, to, assetId: String
    }
    let data: [Transfer]
    let next_before: String?
}

private struct SoraSignerSearch: Decodable {
    let data: SoraSignerExtrinsic
}

private struct SoraHistorySearch: Decodable {
    struct Transaction: Decodable {
        let block: Int64
        let hash, extrinsic_id, time: String
        let success: Int?
    }
    let type: String?
    let data: Transaction?
}

extension NetworkServices {
    static let soraXorAssetID = "0x" + SubstrateRuntime.soraXor.map { String(format: "%02x", $0) }.joined()

    func soraExplorerRows(
        _ chain: Catalog.Network, url: URL, wallet: WalletID, address: String,
        hash: String?, after: HistoryBoundary?, limit: Int, enrichWithPi: Bool = true
    ) async throws -> [HistoryRow] {
        if let hash {
            let data = try await historyHTTPData(at: url.appending(path: "search"), query: [.init(name: "q", value: hash)], retryRateLimit: true)
            let search = try JSONDecoder().decode(SoraHistorySearch.self, from: data)
            guard search.type == "extrinsic", let transaction = search.data, transaction.hash.lowercased() == hash.lowercased() else { return [] }
            if transaction.success == 0 {
                // Failed sends have no transfer event. Legacy local sends reconcile by hash.
                let signed = try JSONDecoder().decode(SoraSignerSearch.self, from: data).data
                guard signed.signer == address,
                      signed.section.lowercased() == "assets", signed.method.lowercased() == "transfer" else { return [] }
                let date = try Self.soraExplorerDate(signed.time)
                let call = try await soraExplorerSignerDetail(signed, url: url, timestamp: Int64(date.timeIntervalSince1970))
                return call.map { [$0.historyRow(chain: chain, wallet: wallet, address: address)] } ?? []
            }
            return try await soraExtrinsicRows(chain, url: url, wallet: wallet, address: address, block: transaction.block,
                                               hash: transaction.hash, extrinsicID: transaction.extrinsic_id, time: transaction.time)
        }

        let endpoint = url.appending(path: "history/transfers").appendingPathComponent(address)
        if let block = after?.block, block < 0 || block == Int64.max {
            throw WalletError.network("Invalid SORA history position. Refresh Activity.")
        }
        // Provider offsets are relative to a fixed, cursor-anchored listing of 32 summaries.
        // Store the individual offset so mixed-network pages can consume any prefix, even inside a batch.
        let pageSize = 32
        var before = after?.sora?.before ?? after?.block.map { "\($0 + 1)-0-0" }
        var offset = after?.sora?.offset ?? 0
        guard (0..<pageSize).contains(offset) else { throw WalletError.network("Invalid SORA history position. Refresh Activity.") }
        var boundary = after
        var visited = Set<String>()
        var previousHash: String?
        var rows: [HistoryRow] = []
        while rows.count < limit {
            try Task.checkCancellation()
            var query = [URLQueryItem(name: "symbol", value: "XOR"), URLQueryItem(name: "limit", value: String(pageSize))]
            if let before {
                guard visited.insert(before).inserted else { throw WalletError.network("SORA history returned a repeated page.") }
                query.append(.init(name: "before", value: before))
            }
            let data = try await historyHTTPData(at: endpoint, query: query, retryRateLimit: true)
            let page = try JSONDecoder().decode(SoraHistoryPage.self, from: data)
            guard let first = page.data.first else {
                guard offset == 0, page.next_before == nil, boundary?.sora == nil else { throw WalletError.network("Incomplete SORA history page.") }
                break
            }
            guard first.block >= 0, first.block < Int64.max, offset < page.data.count else {
                throw WalletError.network("Invalid SORA history page.")
            }
            let anchor = before ?? "\(first.block + 1)-0-0"
            if let boundary, boundary.sora != nil {
                guard page.data[offset].block == boundary.block,
                      boundary.id.isEmpty || boundary.id.hasPrefix(page.data[offset].hash.lowercased() + "/") else {
                    throw WalletError.network("The SORA history page changed. Refresh Activity.")
                }
            }
            // Event records for one extrinsic are adjacent, including across indexer pages. The detail
            // contains every leg, so only its first summary needs expansion.
            let transactions = page.data.indices.dropFirst(offset).filter { index in
                let tx = page.data[index]
                guard tx.assetId.lowercased() == Self.soraXorAssetID, tx.from == address || tx.to == address,
                      tx.hash != previousHash else { return false }
                previousHash = tx.hash
                return true
            }
            // Pi accepts a bounded list of extrinsic hashes for either account role. Ask once per
            // listing page, then use event or archived call details for hashes outside its coverage.
            let hashes = transactions.map { page.data[$0].hash }
            let indexed = enrichWithPi ? try await soraCallsIfAvailable(hashes, chain: chain) : [:]
            var start = transactions.startIndex
            while start < transactions.endIndex && rows.count < limit {
                let end = min(transactions.endIndex, start + min(4, limit - rows.count))
                let batch = try await withThrowingTaskGroup(of: (Int, [HistoryRow]).self) { group in
                    for index in transactions[start..<end] {
                        let tx = page.data[index]
                        group.addTask {
                            if let call = indexed[tx.hash], call.block == tx.block, call.from == tx.from, call.to == tx.to {
                                var result = call.historyRow(chain: chain, wallet: wallet, address: address,
                                                             position: .init(before: anchor, offset: index))
                                result.soraIndexedSend = call.from == address
                                return (index, [result])
                            }
                            let result = try await self.soraExtrinsicRows(
                                chain, url: url, wallet: wallet, address: address, block: tx.block,
                                hash: tx.hash, extrinsicID: tx.extrinsic_id, time: tx.time,
                                position: SoraHistoryPosition(before: anchor, offset: index)
                            )
                            guard result.contains(where: { $0.item?.counterparty == (tx.from == address ? tx.to : tx.from) }) else {
                                throw WalletError.network("The SORA transaction details disagree with its transfer history.")
                            }
                            return (index, result)
                        }
                    }
                    var results: [(Int, [HistoryRow])] = []
                    for try await result in group { results.append(result) }
                    return results.sorted { $0.0 < $1.0 }.flatMap(\.1)
                }
                if let key = boundary, !key.id.isEmpty, key.sora != nil {
                    guard let used = batch.firstIndex(where: { $0.key.id == key.id }) else {
                        throw WalletError.network("The SORA transfer changed. Refresh Activity.")
                    }
                    rows += batch.suffix(from: used + 1)
                } else {
                    rows += batch
                }
                boundary = nil
                start = end
            }
            guard let next = page.next_before else { break }
            before = next
            offset = 0
        }
        return Array(rows.prefix(limit))
    }

    private func soraExtrinsicRows(
        _ chain: Catalog.Network, url: URL, wallet: WalletID, address: String, block: Int64,
        hash: String, extrinsicID: String, time: String, position: SoraHistoryPosition? = nil
    ) async throws -> [HistoryRow] {
        let hash = hash.lowercased()
        guard block >= 0, block < Int64.max, hash.count == 66, hash.hasPrefix("0x"), hash.dropFirst(2).allSatisfy(\.isHexDigit) else {
            throw WalletError.network("Invalid SORA transfer identifier.")
        }
        let legacy = extrinsicID.lowercased() == hash
        let query: [URLQueryItem], endpoint: URL
        if legacy {
            endpoint = url.appending(path: "search")
            query = [.init(name: "q", value: hash)]
        } else {
            let pieces = extrinsicID.split(separator: "-")
            guard pieces.count == 2, Int64(pieces[0]) == block, let index = UInt32(pieces[1]) else {
                throw WalletError.network("Invalid SORA extrinsic index.")
            }
            endpoint = url.appending(path: "history/extrinsic/\(block)/\(index)")
            query = []
        }
        let cacheKey = "\(endpoint.absoluteString)/\(hash)" as NSString
        let detail: Data
        var searchedByHash = false
        if let cached = soraDetailCache.object(forKey: cacheKey) {
            detail = cached as Data
        } else {
            do {
                detail = try await historyHTTPData(at: endpoint, query: query, retryRateLimit: legacy)
            } catch where !legacy {
                try Task.checkCancellation()
                // The archive's lookup by hash has a separate quota from its extrinsic detail route.
                detail = try await historyHTTPData(at: url.appending(path: "search"), query: [.init(name: "q", value: hash)], retryRateLimit: true)
                searchedByHash = true
            }
        }
        let legs: [SoraTransferLeg]
        if legacy {
            // The historical hash lookup often has exact call arguments, but omits events. An archived
            // batch needs the full extrinsic to recover all of its transfers.
            if let direct = try? Self.soraTransferDetails(detail, hash: hash, block: block, address: address, legacySearch: true),
               !direct.isEmpty {
                legs = direct
            } else {
                let search = try JSONDecoder().decode(SoraHistorySearch.self, from: detail)
                guard search.type == "extrinsic", let found = search.data, found.block == block,
                      found.hash.lowercased() == hash, found.extrinsic_id.lowercased() != hash else {
                    throw WalletError.network("The SORA indexer could not resolve the transfer.")
                }
                let result = try await soraExtrinsicRows(chain, url: url, wallet: wallet, address: address, block: block,
                                                         hash: hash, extrinsicID: found.extrinsic_id, time: found.time, position: position)
                soraDetailCache.setObject(detail as NSData, forKey: cacheKey, cost: detail.count)
                return result
            }
        } else {
            let parsed = try Self.soraTransferDetails(detail, hash: hash, block: block, address: address, legacySearch: searchedByHash)
            if searchedByHash && parsed.isEmpty {
                // Hash search omits events for some batches. Wait for the detail quota when the call alone cannot resolve them.
                let full = try await historyHTTPData(at: endpoint, query: query, retryRateLimit: true)
                legs = try Self.soraTransferDetails(full, hash: hash, block: block, address: address, legacySearch: false)
                soraDetailCache.setObject(full as NSData, forKey: cacheKey, cost: full.count)
            } else {
                legs = parsed
            }
        }
        if !searchedByHash { soraDetailCache.setObject(detail as NSData, forKey: cacheKey, cost: detail.count) }
        let date = try Self.soraExplorerDate(time)
        return legs.map { leg in
            let ordinal = legs.count == 1 ? 0 : leg.ordinal
            let order = hash + String(format: "/%010ld", ordinal)
            let key = HistoryBoundary(timestamp: Int64(date.timeIntervalSince1970), id: order, block: block, sora: position)
            let outgoing = leg.from == address
            let item = ActivityItem(
                id: "\(chain.id.rawValue)/\(hash)/\(ordinal)", walletID: wallet, assetID: .native(chain.id),
                direction: outgoing && leg.to == address ? .selfTransfer : outgoing ? .outgoing : .incoming,
                counterparty: outgoing ? leg.to : leg.from, amount: leg.amount, fee: leg.fee, timestamp: date,
                status: .success, hash: hash, explorerURL: chain.explorer?.transactionURL(hash: hash)
            )
            return HistoryRow(key: key, item: item)
        }
    }
}
