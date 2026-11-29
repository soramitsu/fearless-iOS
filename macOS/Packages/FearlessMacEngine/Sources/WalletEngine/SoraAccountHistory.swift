import Foundation
import SSFUtils
import WalletCore

extension NetworkServices {
    /// Pi indexes direct assets.transfer calls by signer and orders ties by hash.
    /// Each returned cursor is scoped to the exact filter, including its upper time bound.
    func soraAccountCalls(address: String, chain: Catalog.Network, url: URL, after: String?,
                          through timestamp: Int64?, limit: Int) async throws -> [(cursor: String, call: SoraIndexedCall)] {
        let query = """
        query WalletXorAccount($filter: HistoryElementFilter!, $first: Int!, $after: Cursor) {
          indexerCapabilities { genesisHash historyReady indexedBlock }
          historyElements(filter: $filter, first: $first, after: $after, orderBy: [TIMESTAMP_DESC, ID_DESC]) {
            edges { cursor node { id type module method blockHeight timestamp address data networkFee execution } }
            pageInfo { hasNextPage }
          }
        }
        """
        var filter: [String: Any] = [
            "address": ["equalTo": address], "module": ["equalTo": "assets"], "method": ["equalTo": "transfer"],
            "data": ["contains": ["assetId": Self.soraXorAssetID]]
        ]
        if let timestamp { filter["timestamp"] = ["lessThanOrEqualTo": timestamp] }
        var results: [(cursor: String, call: SoraIndexedCall)] = []
        var seenCursors = Set(after.map { [$0] } ?? []), seenHashes = Set<String>()
        let unavailable = WalletError.network("The SORA account history index is unavailable.")
        while results.count < limit {
            try Task.checkCancellation()
            let count = min(limit - results.count, 100)
            var variables: [String: Any] = ["filter": filter, "first": count]
            variables["after"] = results.last?.cursor ?? after
            let (page, indexed) = try await soraPiHistory(query, variables: variables, chain: chain, url: url)
            guard let edges = page.edges?.arrayValue, edges.count <= count,
                  let hasNext = page.pageInfo?.hasNextPage?.boolValue, !hasNext || !edges.isEmpty else { throw unavailable }
            for edge in edges {
                guard let cursor = edge.cursor?.stringValue, !cursor.isEmpty, seenCursors.insert(cursor).inserted,
                      let node = edge.node, let call = SoraIndexedCall(row: node, indexedBlock: indexed),
                      call.from == address, timestamp.map({ call.timestamp <= $0 }) != false,
                      call.hash.utf8.count == 66, call.hash.hasPrefix("0x"),
                      call.hash.dropFirst(2).allSatisfy({ $0.isASCII && $0.isHexDigit }),
                      seenHashes.insert(call.hash).inserted else { throw unavailable }
                results.append((cursor, call))
            }
            if !hasNext { break }
        }
        return results
    }
}
