import Foundation
import WalletCore

private struct SoraAccountPage: Decodable {
    struct Transfer: Decodable {
        let hash: String
        let block, ordinal: UInt32
        let timestamp: Int64
        let from, to, amount: String
        let fee: String?
        let success: Bool
    }
    struct Edge: Decodable {
        let cursor: String
        let node: Transfer
    }
    let genesisHash: String
    let fromBlock, throughBlock: UInt32
    let complete, hasNextPage: Bool
    let edges: [Edge]
}

extension NetworkServices {
    func soraPiAccountPage(_ chain: Catalog.Network, url: URL, wallet: WalletID, address: String,
                           state: SoraFeedPosition, limit: Int, hash: String? = nil) async throws -> HistoryBatch {
        let first = min(100, limit)
        var query = [URLQueryItem(name: "first", value: String(first))]
        if let cursor = state.piCursor {
            query.append(.init(name: "after", value: cursor))
        } else if let height = state.throughBlock {
            query.append(.init(name: "throughBlock", value: String(height)))
        }
        if let hash { query.append(.init(name: "hash", value: hash)) }
        let data = try await historyHTTPData(at: url.appendingPathComponent(address), query: query)
        let page = try JSONDecoder().decode(SoraAccountPage.self, from: data)
        let invalid = WalletError.network("Pi could not serve complete SORA 2 account history.")
        guard page.genesisHash == "0x" + chain.id.rawValue, page.complete, page.fromBlock == 1, page.throughBlock >= page.fromBlock,
              state.throughBlock.map({ $0 == page.throughBlock }) != false, page.edges.count <= first,
              !page.hasNextPage || !page.edges.isEmpty else { throw invalid }

        var position = state
        position.throughBlock = page.throughBlock
        var seenIDs = Set<String>(), seenCursors = Set(state.piCursor.map { [$0] } ?? [])
        var previousBlock = page.throughBlock
        let rows = try page.edges.map { edge -> HistoryRow in
            let tx = edge.node
            guard !edge.cursor.isEmpty, edge.cursor.utf8.count <= 4096, seenCursors.insert(edge.cursor).inserted,
                  Self.validSoraHash(tx.hash), hash.map({ $0 == tx.hash }) != false,
                  (page.fromBlock...previousBlock).contains(tx.block), tx.timestamp > 0, !tx.from.isEmpty, !tx.to.isEmpty,
                  tx.from == address || (tx.to == address && tx.success), let amount = Self.soraUnits(tx.amount) else { throw invalid }
            previousBlock = tx.block
            var fee: TokenAmount?
            if let raw = tx.fee {
                guard tx.from == address, let exact = Self.soraUnits(raw) else { throw invalid }
                fee = exact
            }
            let call = SoraIndexedCall(block: tx.block, hash: tx.hash, timestamp: tx.timestamp,
                                       from: tx.from, to: tx.to, amount: amount, fee: fee, success: tx.success)
            let row = call.historyRow(chain: chain, wallet: wallet, address: address, ordinal: tx.ordinal)
            var key = row.key
            guard seenIDs.insert(key.id).inserted else { throw invalid }
            key.soraBefore = position
            position.piCursor = edge.cursor
            key.soraAfter = position
            return HistoryRow(key: key, item: row.item)
        }
        return HistoryBatch(rows: rows, hasMore: page.hasNextPage)
    }

    private static func soraUnits(_ raw: String) -> TokenAmount? {
        let maximum = "340282366920938463463374607431768211455"
        guard raw.utf8.count < maximum.utf8.count || (raw.utf8.count == maximum.utf8.count && raw <= maximum),
              let amount = TokenAmount(units: raw, decimals: 18), amount.units == raw else { return nil }
        return amount
    }

    func soraHistoryByHash(_ hash: String, chain: Catalog.Network, wallet: WalletID, address: String) async throws -> [HistoryRow] {
        guard Self.validSoraHash(hash.lowercased()), let source = chain.history, let url = URL(string: source.url),
              let archive = source.archiveURL else { throw WalletError.unsupportedChain }
        if soraHistoryProvider() == .pi {
            do {
                var state = SoraFeedPosition(provider: .pi, feed: .pi)
                var rows: [HistoryRow] = [], seen = Set<String>()
                while true {
                    try Task.checkCancellation()
                    let batch = try await soraPiAccountPage(chain, url: url, wallet: wallet, address: address,
                                                            state: state, limit: 100, hash: hash.lowercased())
                    for row in batch.rows {
                        guard seen.insert(row.key.id).inserted else { throw WalletError.network("Pi repeated a transfer.") }
                        rows.append(row)
                    }
                    guard batch.hasMore, let next = rows.last?.key.soraAfter else { return rows }
                    state = next
                }
            } catch { try Task.checkCancellation() }
        }
        return try await soraExplorerRows(chain, url: archive, wallet: wallet, address: address, hash: hash, after: nil, limit: 1)
    }
}
