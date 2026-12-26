import Foundation
import WalletCore

private struct SubqueryHistoryResponse: Decodable {
    struct ResponseData: Decodable {
        struct Connection: Decodable { let nodes: [Row] }
        let historyElements: Connection
    }

    struct Row: Decodable {
        struct Transfer: Decodable {
            let from, to, amount: String
            let fee, assetId: String?
            let success: Bool
        }

        let id: String
        let timestamp: String
        let extrinsicHash: String?
        let transfer, assetTransfer: Transfer?
    }

    let data: ResponseData?
    let errors: [GraphQLError]?

    struct GraphQLError: Decodable { let message: String }
}

extension NetworkServices {
    func subqueryHistoryRows(
        _ chain: Catalog.Network,
        url: URL,
        wallet: WalletID,
        address: String,
        hash: String?,
        after: HistoryBoundary?,
        limit: Int
    ) async throws -> [HistoryRow] {
        var variables: [String: Any] = ["account": address, "limit": limit]
        var declarations = "$account: String!, $limit: Int!"
        var filter = "address:{equalTo:$account}, or:[{transfer:{isNull:false}}, {assetTransfer:{isNull:false}}]"
        if let hash {
            variables["hash"] = hash
            declarations += ", $hash: String!"
            filter += ", extrinsicHash:{equalTo:$hash}"
        }
        if let after {
            variables["before"] = String(after.timestamp)
            variables["beforeID"] = after.id
            declarations += ", $before: BigFloat!, $beforeID: String!"
            filter += ", and:[{or:[{timestamp:{lessThan:$before}}, {timestamp:{equalTo:$before}, id:{lessThan:$beforeID}}]}]"
        }
        let query = """
        query WalletHistory(\(declarations)) {
          historyElements(first:$limit, orderBy:[TIMESTAMP_DESC, ID_DESC], filter:{\(filter)}) {
            nodes { id timestamp extrinsicHash transfer assetTransfer }
          }
        }
        """
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let result = try? JSONDecoder().decode(SubqueryHistoryResponse.self, from: data),
              result.errors?.isEmpty != false, let page = result.data else {
            throw WalletError.network("The history indexer is unavailable.")
        }
        let nativeDecimals = chain.assets.first { $0.key == "native" }?.decimals
        return try page.historyElements.nodes.map { row in
            guard let timestamp = Int64(row.timestamp) else {
                throw WalletError.network("The history indexer returned an invalid timestamp.")
            }
            let key = HistoryBoundary(timestamp: timestamp, id: row.id)
            let assetKey = row.transfer == nil ? row.assetTransfer?.assetId.map { "asset:\($0)" } : "native"
            guard let transfer = row.transfer ?? row.assetTransfer, let assetKey,
                  let asset = chain.assets.first(where: { $0.key == assetKey }),
                  let amount = TokenAmount(units: transfer.amount, decimals: asset.decimals),
                  transfer.from == address || transfer.to == address else { return HistoryRow(key: key, item: nil) }
            let outgoing = transfer.from == address
            let selfTransfer = outgoing && transfer.to == address
            // SubQuery indexes a self-transfer once for each side of the same event.
            if selfTransfer && row.id.hasSuffix("-to") {
                return HistoryRow(key: key, item: nil)
            }
            let fee = transfer.fee.flatMap { units in
                nativeDecimals.flatMap { TokenAmount(units: units, decimals: $0) }
            }
            return HistoryRow(key: key, item: ActivityItem(
                id: chain.id.rawValue + "/" + row.id,
                walletID: wallet,
                assetID: AssetID(chainID: chain.id, key: asset.key),
                direction: selfTransfer ? .selfTransfer : outgoing ? .outgoing : .incoming,
                counterparty: outgoing ? transfer.to : transfer.from,
                amount: amount,
                fee: fee,
                timestamp: Date(timeIntervalSince1970: Double(timestamp)),
                status: transfer.success ? .success : .failed,
                hash: row.extrinsicHash,
                explorerURL: row.extrinsicHash.flatMap { chain.explorer?.transactionURL(hash: $0) }
            ))
        }
    }
}
