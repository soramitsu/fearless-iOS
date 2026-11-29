import Foundation
import SSFUtils
import WalletCore

struct SoraIndexedCall: Sendable {
    let block: UInt32
    let hash: String
    let timestamp: Int64
    let from, to: String
    let amount: TokenAmount
    let fee: TokenAmount?
    let success: Bool

    /// Pi and archived SoraMetrics calls encode exact amounts as plain decimal XOR.
    static func amount(decimal value: String) -> TokenAmount? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard fraction.count <= 18 else { return nil }
        let units = String(parts[0]) + fraction + String(repeating: "0", count: 18 - fraction.count)
        return TokenAmount(units: units, decimals: 18)
    }

    fileprivate init?(row: JSON, indexedBlock: UInt32) {
        guard row.type?.stringValue == "CALL", row.module?.stringValue == "assets", row.method?.stringValue == "transfer",
              let id = row.id?.stringValue, let height = row.blockHeight?.unsignedIntValue.flatMap(UInt32.init(exactly:)),
              height > 0, height <= indexedBlock,
              let time = row.timestamp?.unsignedIntValue.flatMap(Int64.init(exactly:)), time > 0,
              let data = row.data, data.assetId?.stringValue == soraXORAssetID,
              let sender = data.from?.stringValue, !sender.isEmpty, row.address?.stringValue == sender,
              let receiver = data.to?.stringValue, !receiver.isEmpty,
              let value = data.amount?.stringValue, let amount = Self.amount(decimal: value),
              let success = row.execution?.success?.boolValue else { return nil }

        if let rawFee = row.networkFee, !rawFee.isNull {
            guard let units = rawFee.stringValue, let value = TokenAmount(units: units, decimals: 18) else { return nil }
            fee = value
        } else {
            fee = nil
        }
        self.block = height
        self.hash = id
        self.timestamp = time
        self.from = sender
        self.to = receiver
        self.amount = amount
        self.success = success
    }
}

extension NetworkServices {
    func soraIndexedCalls(_ hashes: [String], chain: Catalog.Network, url: URL) async throws -> [String: SoraIndexedCall] {
        let requested = Set(hashes.filter { hash in
            hash.utf8.count == 66 && hash.hasPrefix("0x") && hash.dropFirst(2).allSatisfy { $0.isASCII && $0.isHexDigit }
        }).sorted()
        var calls: [String: SoraIndexedCall] = [:]
        // The public GraphQL query plan accepts up to 100 IDs in one direct lookup.
        for start in stride(from: 0, to: requested.count, by: 100) {
            let end = min(start + 100, requested.count)
            let batch = try await fetchSoraIndexedCalls(Set(requested[start..<end]), chain: chain, url: url)
            calls.merge(batch) { first, _ in first }
        }
        return calls
    }

    private func fetchSoraIndexedCalls(_ requested: Set<String>, chain: Catalog.Network, url: URL) async throws -> [String: SoraIndexedCall] {
        let query = """
        query WalletXorCalls($filter: HistoryElementFilter!, $first: Int!) {
          indexerCapabilities { genesisHash historyReady indexedBlock }
          historyElements(filter: $filter, first: $first, orderBy: [ID_ASC]) {
            nodes { id type module method blockHeight timestamp address data networkFee execution }
          }
        }
        """
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let variables: [String: Any] = ["filter": ["id": ["in": requested.sorted()]], "first": requested.count]
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (body, response) = try await session.data(for: request)
        let unavailable = WalletError.network("The SORA call index is unavailable.")
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw unavailable }
        let result = try JSONDecoder().decode(JSON.self, from: body)
        guard result.errors == nil || result.errors?.arrayValue?.isEmpty == true,
              let data = result.data, let capabilities = data.indexerCapabilities,
              capabilities.genesisHash?.stringValue == "0x" + chain.id.rawValue,
              capabilities.historyReady?.boolValue == true,
              let indexed = capabilities.indexedBlock?.unsignedIntValue.flatMap(UInt32.init(exactly:)), indexed > 0,
              let rows = data.historyElements?.nodes?.arrayValue else { throw unavailable }
        var calls: [String: SoraIndexedCall] = [:]
        for row in rows {
            guard let call = SoraIndexedCall(row: row, indexedBlock: indexed), requested.contains(call.hash) else { continue }
            guard calls.updateValue(call, forKey: call.hash) == nil else { throw unavailable }
        }
        return calls
    }
}
