import BigInt
import Foundation
import WalletCore

/// Each RPC cursor is specific to an address. Keep the next signature of every
/// feed, including those that did not contribute a row to the current page.
struct SolanaHistoryPosition: Codable, Hashable, Sendable {
    struct Head: Codable, Hashable, Sendable {
        let signature: String
        let slot: UInt64
    }
    typealias Heads = [String: Head]
    let before: Heads
    let after: Heads
}

extension NetworkServices {
    func solanaHistory(
        _ chain: Catalog.Network, wallet: WalletID, address: String, assets: Set<AssetID>?, after: HistoryBoundary?, limit: Int
    ) async throws -> HistoryBatch {
        // An incoming TransferChecked to an existing ATA need not mention its
        // wallet at all. Only derive addresses for locally catalogued mints.
        let count = min(limit, 4)
        let legacy = after != nil && after?.solana == nil
        // Even a token-only view needs the signer feed when the payment
        // came from other token accounts belonging to an imported wallet.
        var addresses = [address]
        for token in chain.assets where !legacy && token.key.hasPrefix("spl:") {
            let asset = AssetID(chainID: chain.id, key: token.key)
            guard assets?.contains(asset) != false else { continue }
            let payment = try SolanaTokenPayment(asset: asset, sender: address, recipient: address)
            addresses.append(payment.source)
            // A direct credit to an existing secondary account need not mention
            // the owner. Keep the canonical feeds usable on nodes without an owner index.
            do {
                let snapshot = try await solanaTokenSnapshot(payment, forPayment: false)
                let other = snapshot.holdings.map(\.address).filter { $0 != payment.source }
                addresses.append(contentsOf: other.prefix(6))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
            }
        }
        let saved = after?.id == "" ? after?.solana?.before : after?.solana?.after
        guard saved?.keys.allSatisfy({ addresses.contains($0) }) != false else {
            throw WalletError.network("Invalid Solana history feeds.")
        }
        var feeds: [String: ArraySlice<SolanaHistoryPosition.Head>] = [:]
        for key in addresses where saved == nil || saved?[key] != nil {
            let head = saved?[key]
            let inclusive = head?.signature ?? (after?.id == "" ? after?.inclusiveSignature : nil)
            let before = inclusive ?? (legacy ? after?.id : nil)
            var options: [String: Any] = ["commitment": "finalized", "limit": count + (inclusive == nil ? 1 : 0)]
            if let before {
                guard SolanaWire.decode(before, byteCount: 64) != nil else { throw WalletError.network("Invalid Solana history cursor.") }
                options["before"] = before
            }
            guard let records = try await rpc(chain.id, "getSignaturesForAddress", [key, options]) as? [[String: Any]],
                  records.count <= count + (inclusive == nil ? 1 : 0) else {
                throw WalletError.network("Invalid Solana signature history.")
            }
            var entries: [SolanaHistoryPosition.Head] = []
            var seen = Set<String>()
            if let before { seen.insert(before) }
            if let inclusive { entries.append(.init(signature: inclusive, slot: head?.slot ?? .max)) }
            for record in records {
                let slot = try Self.solanaInteger(record["slot"])
                guard let signature = record["signature"] as? String, SolanaWire.decode(signature, byteCount: 64) != nil,
                      seen.insert(signature).inserted, slot <= (entries.last?.slot ?? .max) else {
                    throw WalletError.network("Invalid signature in Solana history.")
                }
                entries.append(.init(signature: signature, slot: slot))
            }
            feeds[key] = entries[...]
        }

        var rows: [HistoryRow] = []
        while rows.count < count {
            let heads = feeds.compactMapValues(\.first)
            // Preserve the RPC order within each feed, including ties in a slot.
            guard let next = addresses.compactMap({ heads[$0] }).max(by: { $0.slot < $1.slot }) else { break }
            let sources = addresses.filter { heads[$0]?.signature == next.signature }
            for source in sources { feeds[source]?.removeFirst() }
            let options: [String: Any] = ["encoding": "jsonParsed", "commitment": "finalized", "maxSupportedTransactionVersion": 1]
            let body = try await rpc(chain.id, "getTransaction", [next.signature, options]) as? [String: Any]
            let row = try Self.solanaHistoryRow(
                body, signature: next.signature, address: address, wallet: wallet, chain: chain,
                tokenAccount: sources.contains(address) ? nil : sources.first
            )
            var key = row.key
            key.solana = .init(before: heads, after: feeds.compactMapValues(\.first))
            rows.append(HistoryRow(key: key, item: row.item))
        }
        return HistoryBatch(rows: rows, hasMore: feeds.values.contains { !$0.isEmpty })
    }

    static func solanaHistoryRow(
        _ response: [String: Any]?, signature: String, address: String, wallet: WalletID, chain: Catalog.Network,
        tokenAccount: String? = nil, walletFeed: Bool = true
    ) throws -> HistoryRow {
        guard let tx = response?["transaction"] as? [String: Any],
              (tx["signatures"] as? [String])?.first == signature,
              let message = tx["message"] as? [String: Any], let accounts = message["accountKeys"] as? [[String: Any]],
              accounts.contains(where: { $0["pubkey"] as? String == (tokenAccount ?? address) }),
              let meta = response?["meta"] as? [String: Any], let error = meta["err"],
              let pre = meta["preBalances"] as? [Any], let post = meta["postBalances"] as? [Any],
              pre.count == accounts.count, post.count == accounts.count,
              let timestamp = try Int64(exactly: solanaInteger(response?["blockTime"])) else {
            throw WalletError.network("Incomplete Solana transaction history.")
        }
        let key = HistoryBoundary(timestamp: timestamp, id: signature, inclusiveSignature: signature)
        let fee = try solanaInteger(meta["fee"])
        let index = accounts.firstIndex { $0["pubkey"] as? String == address }
        // A same-slot overlap can appear at different offsets in two feeds.
        // If the wallet is also indexed, only its feed emits that transaction.
        if tokenAccount != nil, walletFeed, index != nil { return HistoryRow(key: key, item: nil) }
        let token = checkedSPLTransfer(message, meta: meta, accounts: accounts, address: address)
        if let tokenAccount {
            guard let token, token.indexedAccounts.contains(tokenAccount) else {
                return HistoryRow(key: key, item: nil)
            }
        }
        let start = try index.map { try BigUInt(solanaInteger(pre[$0])) } ?? 0
        let end = try index.map { try BigUInt(solanaInteger(post[$0])) + BigUInt($0 == 0 ? fee : 0) } ?? 0
        var direction: ActivityDirection = end > start ? .incoming : end < start ? .outgoing : .other
        var amount = end > start ? end - start : start - end
        var counterparty: String?
        var asset = AssetID.native(chain.id)
        var decimals = 9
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
        } else if let transfer = token {
            asset = transfer.asset
            amount = BigUInt(transfer.units)
            direction = transfer.direction
            decimals = transfer.decimals
            counterparty = transfer.peer
        } else if amount == 0, index != 0 {
            return HistoryRow(key: key, item: nil)
        }
        let item = try ActivityItem(
            id: chain.id.rawValue + "/" + signature, walletID: wallet, assetID: asset,
            direction: direction, counterparty: counterparty, amount: self.amount(amount, decimals: decimals),
            fee: index == 0 ? self.amount(BigUInt(fee), decimals: 9) : nil,
            timestamp: Date(timeIntervalSince1970: Double(timestamp)), status: error is NSNull ? .success : .failed,
            hash: signature, explorerURL: chain.explorer?.transactionURL(hash: signature),
            title: direction == .other ? "Solana transaction" : nil
        )
        return HistoryRow(key: key, item: item)
    }

    private struct TokenPayment {
        let asset: AssetID
        let units: UInt64
        let decimals: Int
        let direction: ActivityDirection
        let peer: String
        let indexedAccounts: Set<String>
    }

    /// Accept an existing secondary destination only with verified ownership
    /// and a matching credit. Account creation must still use the canonical ATA.
    private static func verifiedTokenPayment(
        _ actions: [[String: Any]], offset: Int, meta: [String: Any], accounts: [[String: Any]], address: String
    ) -> TokenPayment? {
        guard let parsed = actions.last?["parsed"] as? [String: Any],
              let fields = parsed["info"] as? [String: Any], let mint = fields["mint"] as? String else { return nil }
        let asset = AssetID(chainID: .solanaMainnet, key: "spl:" + mint)
        guard let network = try? Catalog.chain(.solanaMainnet),
              let decimals = network.assets.first(where: { $0.key == asset.key })?.decimals,
              let precision = UInt64(exactly: decimals) else { return nil }
        let token = SolanaTokenMovement.Asset(
            mint: mint, program: SolanaPrograms.token, decimals: precision, allowsWithheldFee: false
        )
        guard let payment = SolanaTokenMovement.verified(
            actions: actions, accounts: accounts, meta: meta, asset: token,
            associatedProgram: SolanaPrograms.associated, instructionOffset: offset
        ), payment.sender == address || payment.recipient == address,
            SolanaWire.decode(payment.sender) != nil, SolanaWire.decode(payment.recipient) != nil,
            SolanaWire.decode(payment.destination) != nil else { return nil }
        if actions.first?["programId"] as? String == SolanaPrograms.associated {
            guard let route = try? SolanaTokenPayment(asset: asset, sender: payment.sender, recipient: payment.recipient),
                  route.destination == payment.destination else { return nil }
        }
        let incoming = payment.recipient == address
        return TokenPayment(
            asset: asset, units: payment.debit, decimals: decimals,
            direction: incoming ? .incoming : .outgoing, peer: incoming ? payment.sender : payment.recipient,
            indexedAccounts: incoming ? [payment.destination] : payment.sources
        )
    }

    /// The rent for a newly created destination account is not the payment amount.
    /// Restrict attribution to a single checked transfer between known owner ATAs.
    private static func checkedSPLTransfer(
        _ message: [String: Any], meta: [String: Any], accounts: [[String: Any]], address: String
    ) -> TokenPayment? {
        guard let all = message["instructions"] as? [[String: Any]] else { return nil }
        let instructions = Array(all.drop { $0["programId"] as? String == SolanaPrograms.compute })
        if let transfer = verifiedTokenPayment(
            instructions, offset: all.count - instructions.count, meta: meta, accounts: accounts, address: address
        ) {
            return transfer
        }
        guard (1...2).contains(instructions.count),
              let ix = instructions.last, ix["programId"] as? String == SolanaPrograms.token,
              let parsed = ix["parsed"] as? [String: Any], parsed["type"] as? String == "transferChecked",
              let info = parsed["info"] as? [String: Any], let owner = info["authority"] as? String,
              let mint = info["mint"] as? String, let source = info["source"] as? String,
              let destination = info["destination"] as? String, let balance = info["tokenAmount"] as? [String: Any],
              let raw = balance["amount"] as? String, let units = UInt64(raw), units > 0, String(units) == raw,
              let pos = accounts.firstIndex(where: { $0["pubkey"] as? String == destination }),
              let sourcePos = accounts.firstIndex(where: { $0["pubkey"] as? String == source }) else { return nil }
        var recipient: String?
        if instructions.count == 2 {
            let create = instructions[0]
            guard create["programId"] as? String == SolanaPrograms.associated,
                  let data = create["parsed"] as? [String: Any], data["type"] as? String == "createIdempotent",
                  let fields = data["info"] as? [String: Any], fields["account"] as? String == destination,
                  fields["mint"] as? String == mint, let wallet = fields["wallet"] as? String else { return nil }
            recipient = wallet
        }
        for key in ["preTokenBalances", "postTokenBalances"] {
            for row in meta[key] as? [[String: Any]] ?? [] {
                guard let index = try? solanaInteger(row["accountIndex"]) else { return nil }
                guard index == pos || index == sourcePos else { continue }
                guard row["mint"] as? String == mint, let wallet = row["owner"] as? String,
                      row["programId"] == nil || row["programId"] as? String == SolanaPrograms.token else { return nil }
                if index == sourcePos, wallet != owner { return nil }
                if index == pos {
                    guard recipient == nil || recipient == wallet else { return nil }
                    recipient = wallet
                }
            }
        }
        let asset = AssetID(chainID: .solanaMainnet, key: "spl:" + mint)
        guard let recipient, owner == address || recipient == address,
              let payment = try? SolanaTokenPayment(asset: asset, sender: owner, recipient: recipient),
              payment.source == source, payment.destination == destination,
              balance["decimals"] as? Int == Int(payment.decimals) else { return nil }
        let direction: ActivityDirection = owner == recipient ? .selfTransfer : owner == address ? .outgoing : .incoming
        return TokenPayment(
            asset: asset, units: units, decimals: Int(payment.decimals),
            direction: direction, peer: owner == address ? recipient : owner,
            indexedAccounts: [owner == address ? source : destination]
        )
    }
}
