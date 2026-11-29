import BigInt
import Foundation
import WalletCore

extension NetworkServices {
    func solanaHistory(
        _ chain: Catalog.Network, wallet: WalletID, address: String, after: HistoryBoundary?, limit: Int
    ) async throws -> HistoryBatch {
        // Each signature needs a transaction read. Keep public RPC load bounded.
        let count = min(limit, 4)
        let inclusive = after?.id == "" ? after?.inclusiveSignature : nil
        var options: [String: Any] = ["commitment": "finalized", "limit": count + (inclusive == nil ? 1 : 0)]
        if let before = inclusive ?? after?.id {
            guard SolanaWire.decode(before, byteCount: 64) != nil else { throw WalletError.network("Invalid Solana history cursor.") }
            options["before"] = before
        }
        guard let records = try await rpc(chain.id, "getSignaturesForAddress", [address, options]) as? [[String: Any]] else {
            throw WalletError.network("Invalid Solana signature history.")
        }
        var signatures = try records.map { record -> String in
            guard let signature = record["signature"] as? String, SolanaWire.decode(signature, byteCount: 64) != nil else {
                throw WalletError.network("Invalid signature in Solana history.")
            }
            return signature
        }
        if let inclusive { signatures.insert(inclusive, at: 0) }
        var rows: [HistoryRow] = []
        for signature in signatures.prefix(count) {
            let options: [String: Any] = ["encoding": "jsonParsed", "commitment": "finalized", "maxSupportedTransactionVersion": 0]
            let body = try await rpc(chain.id, "getTransaction", [signature, options]) as? [String: Any]
            rows.append(try Self.solanaHistoryRow(body, signature: signature, address: address, wallet: wallet, chain: chain))
        }
        return HistoryBatch(rows: rows, hasMore: signatures.count > count)
    }

    static func solanaHistoryRow(
        _ response: [String: Any]?, signature: String, address: String, wallet: WalletID, chain: Catalog.Network
    ) throws -> HistoryRow {
        guard let tx = response?["transaction"] as? [String: Any],
              (tx["signatures"] as? [String])?.first == signature,
              let message = tx["message"] as? [String: Any], let accounts = message["accountKeys"] as? [[String: Any]],
              let index = accounts.firstIndex(where: { $0["pubkey"] as? String == address }),
              let meta = response?["meta"] as? [String: Any], let error = meta["err"],
              let pre = meta["preBalances"] as? [Any], let post = meta["postBalances"] as? [Any],
              pre.count == accounts.count, post.count == accounts.count,
              let timestamp = try Int64(exactly: solanaInteger(response?["blockTime"])) else {
            throw WalletError.network("Incomplete Solana transaction history.")
        }
        let key = HistoryBoundary(timestamp: timestamp, id: signature, inclusiveSignature: signature)
        let fee = try solanaInteger(meta["fee"])
        let start = try BigUInt(solanaInteger(pre[index]))
        let end = try BigUInt(solanaInteger(post[index])) + BigUInt(index == 0 ? fee : 0)
        var direction: ActivityDirection = end > start ? .incoming : end < start ? .outgoing : .other
        var amount = end > start ? end - start : start - end
        var counterparty: String?
        // For a simple payment, show the reviewed amount and counterparty,
        // including a failed attempt. For other programs show the net SOL change.
        if let instructions = message["instructions"] as? [[String: Any]], instructions.count == 1,
           instructions[0]["programId"] as? String == "11111111111111111111111111111111",
           let parsed = instructions[0]["parsed"] as? [String: Any], parsed["type"] as? String == "transfer",
           let info = parsed["info"] as? [String: Any], let from = info["source"] as? String,
           let to = info["destination"] as? String, from == address || to == address {
            amount = try BigUInt(solanaInteger(info["lamports"]))
            direction = from == to ? .selfTransfer : from == address ? .outgoing : .incoming
            counterparty = from == address ? to : from
        } else if amount == 0, index != 0 {
            return HistoryRow(key: key, item: nil)
        }
        let item = try ActivityItem(
            id: chain.id.rawValue + "/" + signature, walletID: wallet, assetID: .native(chain.id),
            direction: direction, counterparty: counterparty, amount: self.amount(amount, decimals: 9),
            fee: index == 0 ? self.amount(BigUInt(fee), decimals: 9) : nil,
            timestamp: Date(timeIntervalSince1970: Double(timestamp)), status: error is NSNull ? .success : .failed,
            hash: signature, explorerURL: chain.explorer?.transactionURL(hash: signature),
            title: direction == .other ? "Solana transaction" : nil
        )
        return HistoryRow(key: key, item: item)
    }
}
