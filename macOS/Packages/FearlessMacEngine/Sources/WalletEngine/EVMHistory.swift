import BigInt
import Foundation
import WalletCore

private struct BlockscoutPage<Row: Decodable>: Decodable {
    struct Position: Decodable, Hashable {
        let block_number: Int64
        let index: Int
    }

    let items: [Row]
    let next_page_params: Position?
}

private struct BlockscoutAccount: Decodable { let hash: String }

private struct BlockscoutTransaction: Decodable {
    struct Fee: Decodable { let value: String? }
    let hash, value: String
    let timestamp, status: String?
    let from, to: BlockscoutAccount?
    let block_number: Int64?
    let position: Int?
    let fee: Fee?
}

private struct BlockscoutTransfer: Decodable {
    struct Token: Decodable { let address_hash: String }
    struct Amount: Decodable { let value: String? }
    let transaction_hash, timestamp: String
    let from, to: BlockscoutAccount
    let block_number: Int64
    let log_index: Int
    let token: Token
    let total: Amount
}

private struct LedgerHistoryPage: Decodable {
    struct Transaction: Decodable {
        struct Block: Decodable {
            let height: Int64
            let time: String
        }

        let hash, value: String
        let from, to, gas_price, gas_used: String?
        let block: Block?
        let status: Int?
    }

    let data: [Transaction]
    let token: String?
}

private struct EVMHistoryTransfer {
    let hash, from, to, value: String
    let fee: String?
    let success: Bool

    func item(chain: Catalog.Network, wallet: WalletID, address: String, token: Catalog.Token, key: HistoryBoundary) -> ActivityItem? {
        let sender = from.lowercased(), recipient = to.lowercased()
        guard sender == address || recipient == address,
              let amount = TokenAmount(units: value, decimals: token.decimals), amount.units != "0" else { return nil }
        let outgoing = sender == address
        return ActivityItem(
            id: "\(chain.id.rawValue)/\(key.id)",
            walletID: wallet,
            assetID: AssetID(chainID: chain.id, key: token.key),
            direction: outgoing && recipient == address ? .selfTransfer : outgoing ? .outgoing : .incoming,
            counterparty: outgoing ? to : from,
            amount: amount,
            fee: fee.flatMap { TokenAmount(units: $0, decimals: chain.assets.first?.decimals ?? token.decimals) },
            timestamp: Date(timeIntervalSince1970: Double(key.timestamp)),
            status: success ? .success : .failed,
            hash: hash,
            explorerURL: chain.explorer?.transactionURL(hash: hash)
        )
    }
}

extension NetworkServices {
    func evmHistoryRows(
        _ chain: Catalog.Network, source: String, url: URL, wallet: WalletID, address: String,
        assets: Set<AssetID>?, after: HistoryBoundary?, limit: Int
    ) async throws -> [HistoryRow] {
        guard let native = chain.assets.first(where: { $0.key == "native" }) else { throw WalletError.unsupportedChain }
        let account = address.lowercased()
        let endpoint = url.appendingPathComponent(account)
        if source == "ledger" {
            guard assets?.contains(.native(chain.id)) != false else { return [] }
            return try await ledgerHistory(endpoint.appendingPathComponent("txs"), chain: chain, wallet: wallet,
                                           address: account, native: native, after: after, limit: limit)
        }

        return try await withThrowingTaskGroup(of: [HistoryRow].self) { group in
            if assets?.contains(.native(chain.id)) != false {
                group.addTask {
                    try await self.blockscoutHistory(
                        BlockscoutTransaction.self, at: endpoint.appendingPathComponent("transactions"), parameters: [],
                        after: after, limit: limit
                    ) { transaction in
                        guard let timestamp = transaction.timestamp, let block = transaction.block_number,
                              let index = transaction.position, let status = transaction.status else { return nil }
                        let key = try Self.evmHistoryKey(timestamp, block: block, index: index, id: transaction.hash)
                        let transfer = EVMHistoryTransfer(
                            hash: transaction.hash, from: transaction.from?.hash ?? "", to: transaction.to?.hash ?? "",
                            value: transaction.value, fee: transaction.fee?.value, success: status == "ok"
                        )
                        return HistoryRow(key: key, item: transfer.item(chain: chain, wallet: wallet, address: account, token: native, key: key))
                    }
                }
            }
            for token in chain.assets where token.key.hasPrefix("erc20:") && assets?.contains(AssetID(chainID: chain.id, key: token.key)) != false {
                let contract = String(token.key.dropFirst(6)).lowercased()
                group.addTask {
                    try await self.blockscoutHistory(
                        BlockscoutTransfer.self, at: endpoint.appendingPathComponent("token-transfers"),
                        parameters: [URLQueryItem(name: "type", value: "ERC-20"), URLQueryItem(name: "token", value: contract)],
                        after: after, limit: limit
                    ) { transfer in
                        let key = try Self.evmHistoryKey(
                            transfer.timestamp, block: transfer.block_number, index: transfer.log_index,
                            id: "\(transfer.transaction_hash)/\(transfer.log_index)"
                        )
                        let item = transfer.total.value.flatMap { value in
                            guard transfer.token.address_hash.lowercased() == contract else { return nil as ActivityItem? }
                            return EVMHistoryTransfer(
                                hash: transfer.transaction_hash, from: transfer.from.hash, to: transfer.to.hash,
                                value: value, fee: nil, success: true
                            ).item(chain: chain, wallet: wallet, address: account, token: token, key: key)
                        }
                        return HistoryRow(key: key, item: item)
                    }
                }
            }
            var rows: [HistoryRow] = []
            for try await batch in group { rows += batch }
            return Array(rows.sorted { $0.key.precedes($1.key) }.prefix(limit))
        }
    }

    private static func evmHistoryKey(
        _ timestamp: String, block: Int64, index: Int, id: String
    ) throws -> HistoryBoundary {
        let format = Date.ISO8601FormatStyle()
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        guard let date = (try? fractional.parse(timestamp)) ?? (try? format.parse(timestamp)) else {
            throw WalletError.network("Invalid history indexer timestamp.")
        }
        // Within a block, each feed orders its own position descending.
        let order = String(format: "%020lld/%020lld/", block, Int64(index))
        return HistoryBoundary(timestamp: Int64(date.timeIntervalSince1970), id: order + id.lowercased(), block: block)
    }

    private func blockscoutHistory<Row: Decodable>(
        _ rowType: Row.Type, at url: URL, parameters: [URLQueryItem], after: HistoryBoundary?, limit: Int,
        map: (Row) throws -> HistoryRow?
    ) async throws -> [HistoryRow] {
        var rows: [HistoryRow] = []
        var pagePosition = after?.block.map {
            BlockscoutPage<Row>.Position(block_number: $0, index: Int(Int32.max))
        }
        var positions = Set<BlockscoutPage<Row>.Position>()
        while rows.count < limit {
            var query = parameters
            if let pagePosition {
                guard positions.insert(pagePosition).inserted else {
                    throw WalletError.network("The history indexer returned a repeated page.")
                }
                query.append(URLQueryItem(name: "block_number", value: String(pagePosition.block_number)))
                query.append(URLQueryItem(name: "index", value: String(pagePosition.index)))
            }
            let page: BlockscoutPage<Row> = try await evmHistoryResponse(at: url, query: query)
            for row in try page.items.compactMap(map) where after?.precedes(row.key) != false {
                rows.append(row)
            }
            guard let next = page.next_page_params else { break }
            guard !page.items.isEmpty else {
                throw WalletError.network("The history indexer returned an invalid page.")
            }
            pagePosition = next
        }
        return Array(rows.prefix(limit))
    }

    private func ledgerHistory(
        _ url: URL, chain: Catalog.Network, wallet: WalletID, address: String, native: Catalog.Token,
        after: HistoryBoundary?, limit: Int
    ) async throws -> [HistoryRow] {
        var query = [
            URLQueryItem(name: "filtering", value: "true"),
            URLQueryItem(name: "from_height", value: "0"),
            URLQueryItem(name: "order", value: "descending"),
            URLQueryItem(name: "batch_size", value: String(min(max(limit + 1, 10), 100)))
        ]
        if let block = after?.block { query.append(URLQueryItem(name: "to_height", value: String(block))) }
        var token: String?
        var tokens = Set<String>()
        var seen = Set<HistoryBoundary>()
        var rows: [HistoryRow] = []
        while true {
            let parameters = token.map { query + [URLQueryItem(name: "token", value: $0)] } ?? query
            let page: LedgerHistoryPage = try await evmHistoryResponse(at: url, query: parameters)
            for transaction in page.data {
                guard let row = try Self.ledgerRow(transaction, chain: chain, wallet: wallet, address: address, native: native),
                      after?.precedes(row.key) != false, seen.insert(row.key).inserted else { continue }
                rows.append(row)
            }
            rows.sort { $0.key.precedes($1.key) }
            guard let next = page.token, !next.isEmpty else { break }
            guard tokens.insert(next).inserted, !page.data.isEmpty else {
                throw WalletError.network("The history indexer returned an invalid page.")
            }
            // Read the full block containing the last row we return, since
            // the indexer need not order transactions by hash within a block.
            if rows.count >= limit, let cutBlock = rows[limit - 1].key.block,
               let lastBlock = page.data.last?.block?.height, lastBlock < cutBlock { break }
            token = next
        }
        return Array(rows.prefix(limit))
    }

    private static func ledgerRow(
        _ transaction: LedgerHistoryPage.Transaction, chain: Catalog.Network, wallet: WalletID, address: String, native: Catalog.Token
    ) throws -> HistoryRow? {
        guard let block = transaction.block, let status = transaction.status else { return nil }
        let key = try evmHistoryKey(block.time, block: block.height, index: 0, id: transaction.hash)
        let fee = transaction.gas_used.flatMap { BigUInt($0) }.flatMap { gas in
            transaction.gas_price.flatMap { BigUInt($0) }.map { String(gas * $0) }
        }
        let transfer = EVMHistoryTransfer(hash: transaction.hash, from: transaction.from ?? "", to: transaction.to ?? "",
                                          value: transaction.value, fee: fee, success: status == 1)
        return HistoryRow(key: key, item: transfer.item(chain: chain, wallet: wallet, address: address, token: native, key: key))
    }

    private func evmHistoryResponse<Value: Decodable>(at url: URL, query: [URLQueryItem]) async throws -> Value {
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
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw WalletError.network("The history indexer is unavailable.")
        }
        return try JSONDecoder().decode(Value.self, from: data)
    }
}
