import Foundation
import SSFUtils
import WalletCore

let soraXORAssetID = "0x02" + String(repeating: "00", count: 31)
private let invalidHistory = WalletError.network("The SORA history indexer returned inconsistent transfer details.")

private struct SoraTransferPage: Decodable {
    struct Transfer: Decodable {
        let block: UInt32
        let hash, extrinsic_id, from, to, assetId: String
    }

    let data: [Transfer]
    let next_before: String?
}

private struct SoraExtrinsic: Decodable {
    let block: UInt32
    let hash, time, extrinsic_index, section, method: String
    let signer, args_json, events_json: String?
    let success: Int

    struct Search: Decodable {
        let type: String?
        let data: SoraExtrinsic?
    }

    private struct Event: Decodable {
        let s, m: String
        let d: JSON
    }

    struct Transfer: Equatable {
        let from, to: String
        let amount: TokenAmount
    }

    // Current event amounts are base-unit integers, sometimes grouped with commas.
    private static func units(_ value: JSON?) -> TokenAmount? {
        guard let text = value?.stringValue ?? value?.unsignedIntValue.map(String.init) else { return nil }
        let groups = text.components(separatedBy: ",")
        if groups.count > 1 {
            guard (1...3).contains(groups[0].count), groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        return TokenAmount(units: groups.joined(), decimals: 18)
    }

    fileprivate func transferCall() -> Transfer? {
        guard let args_json, let args = try? JSONDecoder().decode(JSON.self, from: Data(args_json.utf8)) else { return nil }
        if section == "assets", method == "transfer",
           (args.assetId?.code?.stringValue ?? args.assetId?.stringValue) == soraXORAssetID,
           let from = args.from?.stringValue ?? signer, let to = args.to?.stringValue {
            // Archived transfers store the asset as a string and the amount in whole XOR.
            let amount = args.assetId?.stringValue != nil
                ? args.amount?.stringValue.flatMap(SoraIndexedCall.amount(decimal:))
                : Self.units(args.amount)
            return amount.map { Transfer(from: from, to: to, amount: $0) }
        }
        if section == "balances", ["transfer", "transferKeepAlive", "transferAllowDeath"].contains(method),
           let from = signer, let to = args.dest?.id?.stringValue ?? args.dest?.stringValue, let amount = Self.units(args.value) {
            return Transfer(from: from, to: to, amount: amount)
        }
        return nil
    }

    private static let clock: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "Europe/Madrid")
        format.dateFormat = "dd/MM/yyyy HH:mm:ss"
        return format
    }()

    func rows(chain: Catalog.Network, wallet: WalletID, address: String, listed: [SoraTransferPage.Transfer]?) throws -> [HistoryRow] {
        guard let date = Self.clock.date(from: time), UInt32(extrinsic_index) != nil, success == 0 || success == 1 else {
            throw invalidHistory
        }
        let events = try events_json.map { try JSONDecoder().decode([Event].self, from: Data($0.utf8)) } ?? []
        var balances: [Transfer] = [], assets: [Transfer] = []
        var fee: TokenAmount?
        for event in events {
            let data = event.d
            if event.s == "transactionPayment", event.m == "TransactionFeePaid" {
                fee = Self.units(data.actualFee ?? data[1])
            } else if event.s == "balances", event.m == "Transfer",
                      let from = (data.from ?? data[0])?.stringValue, let to = (data.to ?? data[1])?.stringValue,
                      let amount = Self.units(data.amount ?? data[2]) {
                balances.append(Transfer(from: from, to: to, amount: amount))
            } else if event.s == "assets", event.m == "Transfer", (data[2]?.code?.stringValue ?? data[2]?.stringValue) == soraXORAssetID,
                      let from = data[0]?.stringValue, let to = data[1]?.stringValue, let amount = Self.units(data[3]) {
                assets.append(Transfer(from: from, to: to, amount: amount))
            }
        }
        // Assets.transfer also emits Balances.Transfer. Retain the multiplicity of distinct
        // payments in a batch while pairing off each mirrored event once.
        var transfers = balances
        var mirrors = balances
        for asset in assets {
            if let match = mirrors.firstIndex(of: asset) { mirrors.remove(at: match) } else { transfers.append(asset) }
        }
        if transfers.isEmpty, let call = transferCall() { transfers = [call] }
        if let listed, !listed.allSatisfy({ row in transfers.contains { $0.from == row.from && $0.to == row.to } }) {
            throw invalidHistory
        }
        return transfers.enumerated().compactMap { offset, transfer in
            let outgoing = transfer.from == address
            guard outgoing || transfer.to == address,
                  listed?.contains(where: { $0.from == transfer.from && $0.to == transfer.to }) != false else { return nil }
            return soraRow(chain: chain, wallet: wallet, address: address, from: transfer.from, to: transfer.to,
                           amount: transfer.amount, fee: fee, date: date, hash: hash, block: block, offset: offset, success: success == 1)
        }
    }
}

// Hash and leg give the same stable identity whether PI or SoraMetrics supplies the details.
private func soraRow(
    chain: Catalog.Network, wallet: WalletID, address: String, from: String, to: String, amount: TokenAmount,
    fee: TokenAmount?, date: Date, hash: String, block: UInt32, offset: Int, success: Bool
) -> HistoryRow {
    let outgoing = from == address
    let leg = hash + "/" + String(format: "%010u", UInt32(offset))
    let key = HistoryBoundary(timestamp: Int64(date.timeIntervalSince1970), id: String(format: "%010u/", block) + leg, block: Int64(block))
    return HistoryRow(key: key, item: ActivityItem(
        id: chain.id.rawValue + "/" + leg, walletID: wallet, assetID: .native(chain.id),
        direction: outgoing && to == address ? .selfTransfer : outgoing ? .outgoing : .incoming,
        counterparty: outgoing ? to : from, amount: amount, fee: fee, timestamp: date,
        status: success ? .success : .failed, hash: hash, explorerURL: chain.explorer?.transactionURL(hash: hash)
    ))
}

extension NetworkServices {
    private func soraExtrinsic(_ url: URL, hash: String, listed: SoraTransferPage.Transfer?) async throws -> SoraExtrinsic? {
        if let listed, let index = UInt32(listed.extrinsic_id.split(separator: "-").last ?? ""),
           listed.extrinsic_id == "\(listed.block)-\(index)" {
            let endpoint = url.appendingPathComponent("history/extrinsic/\(listed.block)/\(index)")
            if let found: SoraExtrinsic = try? await historyResponse(at: endpoint, query: []) {
                guard found.hash == hash, found.block == listed.block, UInt32(found.extrinsic_index) == index else { throw invalidHistory }
                return found
            }
            // The explorer limits each route separately. Search can still resolve a direct call.
            try Task.checkCancellation()
        }
        let result: SoraExtrinsic.Search = try await historyResponse(
            at: url.appendingPathComponent("search"), query: [URLQueryItem(name: "q", value: hash)], retryRateLimit: true
        )
        guard result.type == "extrinsic", let found = result.data else {
            if listed != nil { throw invalidHistory }
            return nil
        }
        guard found.hash == hash, listed.map({ $0.block == found.block }) != false else { throw invalidHistory }
        // Hash search omits events. A batch, proxy or multisig can only be
        // resolved from the events at the block/index that search identified.
        if found.events_json == nil, found.transferCall() == nil, let index = UInt32(found.extrinsic_index) {
            let endpoint = url.appendingPathComponent("history/extrinsic/\(found.block)/\(index)")
            let full: SoraExtrinsic = try await historyResponse(at: endpoint, query: [], retryRateLimit: true)
            guard full.hash == hash, full.block == found.block, UInt32(full.extrinsic_index) == index else { throw invalidHistory }
            return full
        }
        return found
    }

    private func soraRows(
        _ complete: [SoraTransferPage.Transfer], chain: Catalog.Network, url: URL, wallet: WalletID, address: String
    ) async throws -> [HistoryRow] {
        let groups = Dictionary(grouping: complete, by: \.hash)
        guard !groups.isEmpty else { return [] }
        var calls: [String: SoraIndexedCall] = [:]
        if let details = chain.history?.detailsURL {
            // PI can resolve many direct calls in one read. Its archive has gaps.
            calls = (try? await soraIndexedCalls(Array(groups.keys), chain: chain, url: details)) ?? [:]
            try Task.checkCancellation()
        }
        var rows: [HistoryRow] = []
        var missing: [[SoraTransferPage.Transfer]] = []
        for (hash, transfers) in groups {
            if let call = calls[hash], transfers.allSatisfy({ $0.block == call.block && $0.from == call.from && $0.to == call.to }) {
                rows.append(soraRow(chain: chain, wallet: wallet, address: address, from: call.from, to: call.to, amount: call.amount,
                                    fee: call.fee, date: Date(timeIntervalSince1970: Double(call.timestamp)),
                                    hash: call.hash, block: call.block, offset: 0, success: call.success))
            } else {
                missing.append(transfers)
            }
        }
        // Fall back to the explorer's event records for batches and archived extrinsics.
        // Only a few detail requests may be outstanding even for a block with many transfers.
        try await withThrowingTaskGroup(of: [HistoryRow].self) { group in
            for (index, transfers) in missing.enumerated() {
                if index >= 3, let ready = try await group.next() { rows += ready }
                group.addTask {
                    guard let transfer = transfers.first,
                          let detail = try await self.soraExtrinsic(url, hash: transfer.hash, listed: transfer) else { throw invalidHistory }
                    return try detail.rows(chain: chain, wallet: wallet, address: address, listed: transfers)
                }
            }
            for try await ready in group { rows += ready }
        }
        return rows.sorted { $0.key.precedes($1.key) }
    }

    func soraHistoryRows(
        _ chain: Catalog.Network, url: URL, wallet: WalletID, address: String, hash: String?, after: HistoryBoundary?, limit: Int
    ) async throws -> [HistoryRow] {
        if let hash {
            let detail = try await soraExtrinsic(url, hash: hash, listed: nil)
            return try detail?.rows(chain: chain, wallet: wallet, address: address, listed: nil) ?? []
        }
        let endpoint = url.appendingPathComponent("history/transfers").appendingPathComponent(address)
        let query = [URLQueryItem(name: "symbol", value: "XOR"), URLQueryItem(name: "limit", value: String(min(limit + 1, 100)))]
        // The merge may have consumed only part of a block. Replay that block inclusive,
        // then apply the exact extrinsic/event boundary and follow the provider's own cursor.
        var before = after?.block.flatMap(UInt32.init(exactly:)).map { "\(UInt64($0) + 1)-0-0" }
        var seen = Set<String>()
        var listed: [SoraTransferPage.Transfer] = []
        var rows: [HistoryRow] = []
        repeat {
            var parameters = query
            if let before {
                guard seen.insert(before).inserted else { throw invalidHistory }
                parameters.append(URLQueryItem(name: "before", value: before))
            }
            let page: SoraTransferPage = try await historyResponse(at: endpoint, query: parameters, retryRateLimit: true)
            before = page.next_before
            guard !page.data.isEmpty || before == nil else { throw invalidHistory }
            listed += page.data.filter { $0.assetId == soraXORAssetID && ($0.from == address || $0.to == address) }
            // Resolve complete blocks only. A provider page can split an extrinsic's transfers.
            let complete = listed.filter { before == nil || $0.block != page.data.last?.block }
            listed.removeAll { before == nil || $0.block != page.data.last?.block }
            let batch = try await soraRows(complete, chain: chain, url: url, wallet: wallet, address: address)
            rows += batch.filter { after?.precedes($0.key) != false }
        } while before != nil && rows.count < limit
        return Array(rows.prefix(limit))
    }
}
