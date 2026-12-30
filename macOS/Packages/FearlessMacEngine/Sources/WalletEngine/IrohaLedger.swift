import BigInt
import Foundation
import WalletCore
import SSFUtils

/// A combined Activity page can stop partway through a Torii response.
struct IrohaPagePosition: Codable, Hashable, Sendable {
    let cursor: String?
    let skipThrough: String?
    // Keep the page containing the row as well as the continuation. Another chain may fill
    // the combined page before Activity consumes even the first row of this one.
    var nextCursor: String? = nil
    var before: Self { Self(cursor: cursor, skipThrough: nil) }
}

struct IrohaLedger {
    let deployment: IrohaConnectNetwork
    let session: URLSession

    private var ledger: NativeXorTransfer.Ledger { deployment == .taira ? .taira : .minamoto }
    private var genesis: String { ledger.genesis }
    private var xor: String { ledger.xor }

    private struct Identity: Decodable {
        let network_id: String
        let network_prefix: Int
    }

    private struct Definition: Decodable {
        struct Spec: Decodable { let scale: Int }
        let id, alias: String
        let spec: Spec
    }

    private struct Page<Item: Decodable>: Decodable {
        let items: [Item]
        let next_cursor: String?

        private enum Keys: CodingKey { case items, next_cursor }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            items = try container.decode([Item].self, forKey: .items)
            next_cursor = try container.decode(String?.self, forKey: .next_cursor)
        }
    }

    private struct Holding: Decodable {
        let account_id, asset, scope, quantity: String
    }

    private struct Movement: Decodable {
        let id, type, account_id, asset_definition_id, status, direction, amount: String
        let timestamp_ms: Int64
        let block_height: UInt64?
        let nexus_fee_receipt: XorFeeReceipt?
        let result_ok: Bool
        let counterparty_account_id, tx_hash: String?
    }

    private var invalid: WalletError { .network("Could not verify \(deployment.displayName) data.") }

    private func request<T: Decodable>(_ path: String, filter: String? = nil, cursor: String? = nil,
                                       query: [URLQueryItem]? = nil, body: Data? = nil) async throws -> T {
        guard let reply: T = try await find(path, filter: filter, cursor: cursor, query: query, body: body) else { throw invalid }
        return reply
    }

    /// Nil when Torii answers that it does not know the resource.
    private func find<T: Decodable>(_ path: String, filter: String? = nil, cursor: String? = nil,
                                    query: [URLQueryItem]? = nil, body: Data? = nil) async throws -> T? {
        guard var url = URLComponents(string: deployment.rawValue) else { throw invalid }
        url.path = "/v1/" + path
        url.queryItems = query
        if let filter {
            url.queryItems = [.init(name: "filter", value: filter), .init(name: "limit", value: "100")]
            if let cursor {
                guard (1...4096).contains(cursor.utf8.count), cursor.utf8.allSatisfy({
                    (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
                }) else { throw invalid }
                url.queryItems?.append(.init(name: "cursor", value: cursor))
            }
        }
        guard let endpoint = url.url else { throw invalid }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            guard deployment.walletSendEnabled, path == "pipeline/transactions", !body.isEmpty else { throw invalid }
            request.httpMethod = "POST"
            request.setValue("application/x-norito", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
        if body == nil, (response as? HTTPURLResponse)?.statusCode == 404, response.url == endpoint { return nil }
        guard let http = response as? HTTPURLResponse, http.url == endpoint,
              http.statusCode == 200 || (body != nil && http.statusCode == 202) else { throw invalid }
        try requireCompleteRouting(http, accountPage: path.hasPrefix("accounts/") && filter != nil)
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_048_576 else { throw invalid }
            data.append(byte)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func requireCompleteRouting(_ response: HTTPURLResponse, accountPage: Bool) throws {
        func header(_ key: String) -> String? { response.value(forHTTPHeaderField: key) }
        guard header("Content-Range") == nil else { throw invalid }
        if accountPage, response.mimeType?.lowercased() != "application/json" { throw invalid }
        if response.allHeaderFields.keys.contains(where: {
            ($0 as? String)?.lowercased().hasPrefix("x-iroha-fanout-routes-") == true
        }) {
            guard let attempted = header("x-iroha-fanout-routes-attempted"),
                  let count = UInt64(attempted), count > 0, String(count) == attempted,
                  header("x-iroha-fanout-routes-succeeded") == attempted,
                  header("x-iroha-fanout-routes-failed") == "0",
                  header("x-iroha-fanout-routes-denied") == "0",
                  header("x-iroha-fanout-routes-unavailable") == "0",
                  header("x-iroha-fanout-routes-not-found") == "0" else { throw invalid }
        } else if accountPage {
            guard header("x-iroha-route-lane-id") == "0",
                  header("x-iroha-route-dataspace-id") == "0",
                  let via = header("x-iroha-routed-by"),
                  ["local", "proxy", "external"].contains(via) else { throw invalid }
        }
    }

    func verifyTerms() async throws {
        guard deployment.walletSendEnabled else { throw WalletError.unsupportedChain }
        let capabilities: NativeXorTransfer.Capabilities = try await request("node/capabilities")
        try NativeXorTransfer.verify(ledger: ledger, capabilities: capabilities)
        let parameters: NativeXorTransfer.Parameters = try await request("parameters")
        try NativeXorTransfer.verify(ledger: ledger, parameters: parameters)
    }

    /// The fee of the next payment from `address`, under the verified terms.
    func paymentFee(from address: String) async throws -> NativeXorTransfer.Fee {
        guard ledger.recordsKeys else { return .transfer }
        let account: NativeXorTransfer.Account? = try await find("accounts/" + address)
        return NativeXorTransfer.fee(ledger: ledger, account: account)
    }

    func submit(_ bytes: Data, hash: String) async throws {
        struct Receipt: Decodable {
            struct Payload: Decodable { let signed_transaction_hash, entrypoint_hash, tx_hash: String? }
            let payload: Payload
        }
        guard deployment.walletSendEnabled, !bytes.isEmpty, NativeXorTransfer.isTransactionHash(hash) else { throw invalid }
        let receipt: Receipt = try await request("pipeline/transactions", body: bytes)
        guard NativeXorTransfer.matchesReceipt(
            hash: hash, entrypoint: receipt.payload.entrypoint_hash,
            signed: receipt.payload.signed_transaction_hash, legacy: receipt.payload.tx_hash
        )
        else { throw WalletError.network("Unexpected receipt. Check Activity before sending again.") }
    }

    /// The outcome in the ledger's state. A queue or cache can report failure
    /// before the transaction reaches it, so those answers settle nothing.
    func answer(_ hash: String) async throws -> HoldRule.IrohaAnswer {
        struct Response: Decodable {
            struct Status: Decodable { let kind: String; let block_height: UInt64? }
            let hash, scope, resolved_from: String
            let status: Status
        }
        guard NativeXorTransfer.isTransactionHash(hash) else { throw invalid }
        guard let reply: Response = try await find("pipeline/transactions/status", query: [
            .init(name: "hash", value: hash), .init(name: "scope", value: "global")
        ]) else { return .unsettled }
        guard NativeXorTransfer.matches(hash: hash, reported: reply.hash), reply.scope == "global" else { throw invalid }
        guard reply.resolved_from == "state" else { return .unsettled }
        switch reply.status.kind {
        case "Applied" where (reply.status.block_height ?? 0) > 0: return .applied
        case "Rejected", "Expired": return .rejected
        default: return .unsettled
        }
    }

    func finality(_ hash: String) async throws -> FinalityRead {
        switch try await answer(hash) {
        case .applied: return .confirmed(nil)
        case .rejected: throw WalletError.transferRejected("Transfer rejected or expired.")
        case .unsettled: return .waiting
        }
    }

    private func verify(_ address: String) async throws {
        // Offline ML-DSA keys must not enter query URLs, even on refresh.
        guard address.utf8.count <= 256 else { throw WalletError.unsupportedChain }
        guard deployment.accepts(address: address) else { throw invalid }
        let identity: Identity = try await request("accounts/capabilities")
        guard identity.network_id == genesis, identity.network_prefix == deployment.addressPrefix else { throw invalid }
        let definition: Definition = try await request("assets/definitions/" + xor)
        guard definition.id == xor, definition.alias == "xor#universal", definition.spec.scale == 9 else { throw invalid }
    }

    /// Torii quantities are decimal strings. Never round a fractional unit through floating point.
    static func units(_ value: String) throws -> BigUInt {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard value.utf8.count <= 155, (1...2).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              parts[0].count == 1 || parts[0].first != "0" else { throw WalletError.network("Invalid XOR amount.") }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard fraction.count <= 9,
              let units = BigUInt(String(parts[0]) + fraction + String(repeating: "0", count: 9 - fraction.count)),
              units.bitWidth <= 511 else { throw WalletError.network("Invalid XOR amount.") }
        return units
    }

    func funds(address: String) async throws -> Funds {
        try await verify(address)
        let page: Page<Holding> = try await request("accounts/\(address)/assets", filter: "asset = \"\(xor)\"")
        // Both definitions have global scope. A second row or cursor is not a complete single balance.
        guard page.next_cursor == nil, page.items.count <= 1 else { throw invalid }
        guard let item = page.items.first else { return Funds(free: 0, total: 0, transferable: 0, minimum: 0, exists: false) }
        guard item.account_id == address, item.asset == xor, item.scope == "global" else { throw invalid }
        let total = try Self.units(item.quantity)
        return Funds(free: total, total: total, transferable: total, minimum: 0, exists: true)
    }

    func history(wallet: WalletID, address: String, after: HistoryBoundary?, limit: Int) async throws -> HistoryBatch {
        try await verify(address)
        var cursor = after?.iroha?.nextCursor ?? after?.iroha?.cursor
        var skip = after?.iroha?.skipThrough
        var seen = Set<String>()
        var rows: [HistoryRow] = []
        let filter = "asset_definition_id = \"\(xor)\" and type = \"TRANSFER\""
        // Sparse histories return empty pages with a continuation. Bound a refresh even for a new account.
        for _ in 0..<6 {
            guard seen.insert(cursor ?? "").inserted else { throw invalid }
            let page: Page<Movement> = try await request("accounts/\(address)/history", filter: filter, cursor: cursor)
            guard page.items.count <= 100, page.next_cursor.map({ !seen.contains($0) }) ?? true else { throw invalid }
            for (index, movement) in page.items.enumerated() {
                if let boundary = skip {
                    if movement.id == boundary { skip = nil }
                    continue
                }
                let last = index + 1 == page.items.count
                let next = last ? page.next_cursor : nil
                let position = IrohaPagePosition(cursor: cursor, skipThrough: next == nil ? movement.id : nil, nextCursor: next)
                let item = try activity(movement, wallet: wallet, address: address)
                let key = HistoryBoundary(timestamp: movement.timestamp_ms / 1000, id: movement.id, iroha: position)
                rows.append(HistoryRow(key: key, item: item))
                if rows.count >= limit { return HistoryBatch(rows: rows, hasMore: !last || page.next_cursor != nil) }
            }
            if page.next_cursor == nil {
                guard skip == nil else { throw invalid }
                return HistoryBatch(rows: rows, hasMore: false)
            }
            cursor = page.next_cursor
            if !rows.isEmpty { return HistoryBatch(rows: rows, hasMore: true) }
        }
        guard skip == nil else { throw invalid }
        let key = HistoryBoundary(timestamp: 0, id: "", iroha: .init(cursor: cursor, skipThrough: nil))
        return HistoryBatch(rows: [.init(key: key, item: nil)], hasMore: true)
    }

    private func activity(_ row: Movement, wallet: WalletID, address: String) throws -> ActivityItem {
        guard !row.id.isEmpty, row.id.utf8.count <= 1024, row.type == "TRANSFER", row.account_id == address,
              row.asset_definition_id == xor, row.timestamp_ms > 0 else { throw invalid }
        let status: ActivityStatus
        switch row.status {
        case "SUCCESS" where row.result_ok: status = .success
        case "FAILED", "REJECTED":
            guard !row.result_ok else { throw invalid }
            status = .failed
        default: throw invalid
        }
        let direction: ActivityDirection
        switch row.direction {
        case "incoming": direction = .incoming
        case "outgoing": direction = .outgoing
        case "self": direction = .selfTransfer
        default: throw invalid
        }
        let peer = direction == .selfTransfer ? address : row.counterparty_account_id
        let amount = try Self.units(row.amount)
        guard amount > 0, let peer, deployment.accepts(address: peer) else { throw invalid }
        var settled: TokenAmount?
        if direction != .incoming,
           let value = row.nexus_fee_receipt?.paid(by: address, asset: xor, height: row.block_height, hash: row.tx_hash),
           let charged = try? Self.units(value), charged > 0 {
            settled = try NetworkServices.amount(charged, decimals: 9)
        }
        return try ActivityItem(
            id: deployment.chainID.rawValue + "/" + row.id, walletID: wallet, assetID: .native(deployment.chainID),
            direction: direction, counterparty: peer, amount: NetworkServices.amount(amount, decimals: 9), fee: settled,
            timestamp: Date(timeIntervalSince1970: Double(row.timestamp_ms) / 1000), status: status,
            hash: row.tx_hash, explorerURL: nil
        )
    }
}

/// Review and sign only the exact payment produced from the wallet form. The
/// production transport remains independent of IrohaConnect dApp permissions.
struct ReviewedXorPayment {
    let payment: NativeXorTransfer
    let review: IrohaReviewedTransaction
    let fee: NativeXorTransfer.Fee

    /// `publicKey` is the wallet's key for `from`. An address of data model 5 does not hold it.
    init(network: IrohaConnectNetwork, publicKey: Data, from: String, recipient: String, amount: String,
         fee: NativeXorTransfer.Fee, now: Date) throws {
        let ledger: NativeXorTransfer.Ledger = network == .taira ? .taira : .minamoto
        let time = now.timeIntervalSince1970 * 1000
        guard time.isFinite, time > 0, time < Double(UInt64.max) else { throw NativeXorTransfer.Failure.expired }
        self.fee = fee
        payment = try NativeXorTransfer(ledger: ledger, sender: publicKey, recipient: network.accountID(address: recipient),
                                        amount: amount, fee: fee.limit, created: UInt64(time))
        review = try IrohaReviewedTransaction(payload: payment.payload, network: network, networkID: ledger.networkID,
                                              publicKey: payment.sender, account: from, now: now, irohaHash: NativeXorTransfer.digest)
        guard case let .transfer(transfer) = review.operation, transfer.recipient == recipient,
              transfer.assetID == ledger.xor, transfer.amount == amount, transfer.dataspaceID == nil,
              review.feeLimits.count == 1, review.feeLimits[0].component == "Nexus",
              review.feeLimits[0].assetID == ledger.xor, review.feeLimits[0].amount == fee.limit, review.gasLimit == nil else {
            throw IrohaTransactionReviewError.invalid
        }
    }

    func authorize(wallet: WalletID, signer: any IrohaConnectSigning, approval: UserApproval) async throws -> Data {
        try review.checkTime()
        let signature = try await signer.signTransaction(walletID: wallet, approval: approval, transaction: review)
        return try payment.finalize(signature: signature, now: UInt64(Date().timeIntervalSince1970 * 1000))
    }
}
