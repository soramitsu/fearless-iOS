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

}

extension SoraIndexedCall {
    init?(row: JSON, indexedBlock: UInt32) {
        guard row.type?.stringValue == "CALL", row.module?.stringValue == "assets", row.method?.stringValue == "transfer",
              let id = row.id?.stringValue, let height = row.blockHeight?.unsignedIntValue.flatMap(UInt32.init(exactly:)),
              height > 0, height <= indexedBlock,
              let time = row.timestamp?.unsignedIntValue.flatMap(Int64.init(exactly:)), time > 0,
              let data = row.data, data.assetId?.stringValue == NetworkServices.soraXorAssetID,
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

    func soraPiHistory(_ query: String, variables: [String: Any], chain: Catalog.Network, url: URL) async throws -> (JSON, UInt32) {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (body, response) = try await session.data(for: request)
        let unavailable = WalletError.network("The SORA history index is unavailable.")
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw unavailable }
        let result = try JSONDecoder().decode(JSON.self, from: body)
        guard result.errors == nil || result.errors?.arrayValue?.isEmpty == true,
              let data = result.data, let capabilities = data.indexerCapabilities,
              capabilities.genesisHash?.stringValue == "0x" + chain.id.rawValue, capabilities.historyReady?.boolValue == true,
              let indexed = capabilities.indexedBlock?.unsignedIntValue.flatMap(UInt32.init(exactly:)), indexed > 0,
              let page = data.historyElements else { throw unavailable }
        return (page, indexed)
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
        let variables: [String: Any] = ["filter": ["id": ["in": requested.sorted()]], "first": requested.count]
        let (page, indexed) = try await soraPiHistory(query, variables: variables, chain: chain, url: url)
        let unavailable = WalletError.network("The SORA call index is unavailable.")
        guard let rows = page.nodes?.arrayValue else { throw unavailable }
        var calls: [String: SoraIndexedCall] = [:]
        for row in rows {
            guard let call = SoraIndexedCall(row: row, indexedBlock: indexed), requested.contains(call.hash) else { continue }
            guard calls.updateValue(call, forKey: call.hash) == nil else { throw unavailable }
        }
        return calls
    }
}

extension SoraIndexedCall {
    func historyRow(chain: Catalog.Network, wallet: WalletID, address: String, position: SoraHistoryPosition? = nil) -> HistoryRow {
        let outgoing = from == address
        let item = ActivityItem(
            id: "\(chain.id.rawValue)/\(hash)/0", walletID: wallet, assetID: .native(chain.id),
            direction: outgoing && to == address ? .selfTransfer : outgoing ? .outgoing : .incoming,
            counterparty: outgoing ? to : from, amount: amount, fee: outgoing ? fee : nil,
            timestamp: Date(timeIntervalSince1970: Double(timestamp)), status: success ? .success : .failed,
            hash: hash, explorerURL: chain.explorer?.transactionURL(hash: hash)
        )
        return HistoryRow(key: .init(timestamp: timestamp, id: hash + "/0000000000", block: Int64(block), sora: position), item: item)
    }
}

extension NetworkServices {
    func soraCallsIfAvailable(_ hashes: [String], chain: Catalog.Network) async throws -> [String: SoraIndexedCall] {
        guard !hashes.isEmpty, let primary = chain.history.flatMap({ URL(string: $0.url) }) else { return [:] }
        do { return try await soraIndexedCalls(hashes, chain: chain, url: primary) }
        catch { try Task.checkCancellation(); return [:] }
    }

    func soraHistoryByHash(_ hash: String, chain: Catalog.Network, wallet: WalletID, address: String) async throws -> [HistoryRow] {
        if soraHistoryProvider() == .pi, let call = try await soraCallsIfAvailable([hash], chain: chain)[hash] {
            return call.from == address || call.to == address ? [call.historyRow(chain: chain, wallet: wallet, address: address)] : []
        }
        guard let archive = chain.history?.archiveURL else { throw WalletError.unsupportedChain }
        return try await soraExplorerRows(chain, url: archive, wallet: wallet, address: address, hash: hash, after: nil, limit: 1, enrichWithPi: false)
    }
}
