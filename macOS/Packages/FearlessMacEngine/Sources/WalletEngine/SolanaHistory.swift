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
        // wallet at all, so the accounts of the held tokens are read as well.
        let count = min(limit, 4)
        let legacy = after != nil && after?.solana == nil
        // Even a token-only view needs the signer feed when the payment
        // came from other token accounts belonging to an imported wallet.
        let saved = after?.id == "" ? after?.solana?.before : after?.solana?.after
        var addresses = [address]
        if let saved {
            // A page continues the feeds it started with, even when a token was sold since.
            guard saved.count <= Self.solanaFeedLimit, saved.keys.allSatisfy({ SolanaWire.decode($0) != nil }) else {
                throw WalletError.network("Invalid Solana history feeds.")
            }
            addresses += saved.keys.filter { $0 != address }.sorted()
        } else if !legacy {
            addresses += try await solanaTokenFeeds(chain, owner: address, assets: assets)
        }
        let labels = await store.tokenRecords(of: address, on: chain.id)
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
                tokenAccount: sources.contains(address) ? nil : sources.first, feeds: addresses, assets: assets, labels: labels
            )
            var key = row.key
            key.solana = .init(before: heads, after: feeds.compactMapValues(\.first))
            rows.append(HistoryRow(key: key, item: row.item))
        }
        return HistoryBatch(rows: rows, hasMore: feeds.values.contains { !$0.isEmpty })
    }

    /// One request is made for each feed and page.
    private static let solanaFeedLimit = 24

    /// Token accounts whose own history is read: the associated accounts of the catalog's
    /// tokens, their other accounts, and up to ten other held tokens, verified ones first.
    /// The page of a single token always reads that token.
    private func solanaTokenFeeds(_ chain: Catalog.Network, owner: String, assets: Set<AssetID>?) async throws -> [String] {
        if let assets, !assets.contains(where: { $0.key.hasPrefix("spl:") }) { return [] }
        var held: [String: [String]] = [:]
        do {
            let inventory = try await solanaInventory(owner)
            held = Dictionary(grouping: inventory.holdings.sorted { $0.units > $1.units }, by: { "spl:" + $0.mint }).mapValues { $0.map(\.address) }
        } catch is CancellationError {
            throw CancellationError()
        } catch { try Task.checkCancellation() }
        let listed = Set(chain.assets.map(\.key))
        var records = await store.tokenRecords(of: owner, on: chain.id)
        if records.isEmpty, held.keys.contains(where: { !listed.contains($0) }) {
            // Activity can open before the first balance reading, which tells tokens from collectibles.
            _ = await solanaHeldTokens(owner, listed: Catalog().assets().filter { $0.chainID == chain.id && !$0.id.isNative })
            records = await store.tokenRecords(of: owner, on: chain.id)
        }
        for record in records where held[record.key] == nil { held[record.key] = record.accounts }
        var feeds: [String] = []
        for token in chain.assets where token.key.hasPrefix("spl:") && assets?.contains(AssetID(chainID: chain.id, key: token.key)) != false {
            let associated = try SolanaTokenPayment(asset: AssetID(chainID: chain.id, key: token.key), sender: owner, recipient: owner).source
            feeds.append(associated)
            feeds += (held[token.key] ?? []).filter { $0 != associated }.prefix(6)
        }
        let others = records.filter { !listed.contains($0.key) && (assets?.contains(AssetID(chainID: chain.id, key: $0.key)) ?? true) }
            .sorted { ($0.trust == .verified ? 0 : 1, $0.key) < ($1.trust == .verified ? 0 : 1, $1.key) }
        feeds += others.compactMap { (held[$0.key] ?? $0.accounts).first }.prefix(10)
        return Array(feeds.prefix(Self.solanaFeedLimit - 1))
    }

    static func solanaHistoryRow(
        _ response: [String: Any]?, signature: String, address: String, wallet: WalletID, chain: Catalog.Network,
        tokenAccount: String? = nil, walletFeed: Bool = true, feeds: [String] = [], assets: Set<AssetID>? = nil, labels: [TokenRecord] = []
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
        let start = try index.map { try BigUInt(solanaInteger(pre[$0])) } ?? 0
        let end = try index.map { try BigUInt(solanaInteger(post[$0])) + BigUInt($0 == 0 ? fee : 0) } ?? 0
        let changes = token == nil && error is NSNull ? tokenChanges(meta, accounts: accounts, address: address) : []
        if let tokenAccount {
            // A transaction that touches two of the feeds belongs to the first of them.
            let touched = token?.indexedAccounts ?? changes.reduce(into: Set()) { $0.formUnion($1.accounts) }
            guard touched.contains(tokenAccount), token != nil || (feeds.first(where: touched.contains) ?? tokenAccount) == tokenAccount else {
                return HistoryRow(key: key, item: nil)
            }
        }
        var direction: ActivityDirection = end > start ? .incoming : end < start ? .outgoing : .other
        var amount = end > start ? end - start : start - end
        var counterparty: String?
        var asset = AssetID.native(chain.id)
        var decimals = 9
        var isExchange = false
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
        } else if let change = changes.first(where: { assets?.contains($0.asset) == true }) ?? changes.first(where: \.isCredit) ?? changes.first {
            // A payment made by another program or together with others: show what
            // the token balance says. An exchange for SOL or another token has no direction.
            var rent = BigUInt(0)
            for position in accounts.indices where position != index {
                let (old, new) = try (solanaInteger(pre[position]), solanaInteger(post[position]))
                if (old == 0) != (new == 0) { rent += BigUInt(max(old, new)) }
            }
            isExchange = changes.count > 1 || (change.isCredit ? start > end && start - end > rent : end > start && end - start > rent)
            asset = change.asset
            amount = change.units
            decimals = change.decimals
            direction = change.isCredit ? isExchange ? .other : .incoming : .outgoing
        } else if amount == 0, index != 0 {
            return HistoryRow(key: key, item: nil)
        }
        let item = try ActivityItem(
            id: chain.id.rawValue + "/" + signature, walletID: wallet, assetID: asset,
            direction: direction, counterparty: counterparty, amount: self.amount(amount, decimals: decimals),
            fee: index == 0 ? self.amount(BigUInt(fee), decimals: 9) : nil,
            timestamp: Date(timeIntervalSince1970: Double(timestamp)), status: error is NSNull ? .success : .failed,
            hash: signature, explorerURL: chain.explorer?.transactionURL(hash: signature),
            title: direction == .other || isExchange ? "Solana transaction" : nil, assetSymbol: tokenSymbol(asset, chain: chain, labels: labels)
        )
        return HistoryRow(key: key, item: item)
    }

    /// The name of a token that no catalog lists, which may no longer be held.
    private static func tokenSymbol(_ asset: AssetID, chain: Catalog.Network, labels: [TokenRecord]) -> String? {
        guard asset.key.hasPrefix("spl:"), !chain.assets.contains(where: { $0.key == asset.key }) else { return nil }
        let mint = String(asset.key.dropFirst(4)), known = labels.first { $0.key == asset.key }?.symbol ?? ""
        return SolanaVerifiedTokens.entries[mint]?.symbol ?? TokenLabel.symbol(known, address: mint, trust: .unverified)
    }

    /// How much of one token the wallet gained or lost in a transaction.
    private struct TokenChange {
        let asset: AssetID
        let units: BigUInt
        let isCredit: Bool
        let decimals: Int
        let accounts: Set<String>
    }

    /// The net change of every token of the wallet, from the balances the node recorded.
    /// Nothing when they do not add up.
    private static func tokenChanges(_ meta: [String: Any], accounts: [[String: Any]], address: String) -> [TokenChange] {
        struct Side { var mine = BigInt(0), all = BigInt(0) }
        struct Mint { let decimals: UInt64; let program: String; var before = Side(), after = Side(); var units: [String: BigInt] = [:] }
        var mints: [String: Mint] = [:]
        for (field, isAfter) in [("preTokenBalances", false), ("postTokenBalances", true)] {
            guard let rows = meta[field] as? [[String: Any]] else { return [] }
            var seen = Set<UInt64>()
            for row in rows {
                guard let index = try? solanaInteger(row["accountIndex"]), index < UInt64(accounts.count), seen.insert(index).inserted,
                      let account = accounts[Int(index)]["pubkey"] as? String, let mint = row["mint"] as? String, SolanaWire.decode(mint) != nil,
                      let owner = row["owner"] as? String, let program = row["programId"] as? String, SolanaPrograms.isToken(program),
                      let value = row["uiTokenAmount"] as? [String: Any], let decimals = try? solanaInteger(value["decimals"]), decimals <= UInt64(UInt8.max),
                      let text = value["amount"] as? String, let units = UInt64(text), String(units) == text else { return [] }
                var entry = mints[mint] ?? Mint(decimals: decimals, program: program)
                guard entry.decimals == decimals, entry.program == program else { return [] }
                let amount = BigInt(units)
                if owner == address { entry.units[account, default: 0] += isAfter ? amount : -amount }
                if isAfter { entry.after.all += amount } else { entry.before.all += amount }
                if owner == address { if isAfter { entry.after.mine += amount } else { entry.before.mine += amount } }
                mints[mint] = entry
            }
        }
        return mints.compactMap { mint, entry -> TokenChange? in
            let net = entry.after.mine - entry.before.mine
            guard net != 0 else { return nil }
            // What others lost must cover what this wallet gained, unless the token was
            // issued or destroyed. Only Token-2022 may withhold a part.
            let others = (entry.after.all - entry.after.mine) - (entry.before.all - entry.before.mine), sum = others + net
            guard others == 0 || (others > 0) == (net > 0) || sum == 0 || (entry.program == SolanaPrograms.token2022 && sum < 0) else { return nil }
            let touched = entry.units.filter { $0.value != 0 }.keys
            return TokenChange(asset: AssetID(chainID: .solanaMainnet, key: "spl:" + mint), units: net.magnitude, isCredit: net > 0,
                               decimals: Int(entry.decimals), accounts: Set(touched))
        }.sorted { $0.asset.key < $1.asset.key }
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
        guard let route = token(mint, action: actions.last, fields: fields) else { return nil }
        let token = SolanaTokenMovement.Asset(
            mint: mint, program: route.program, decimals: UInt64(route.decimals), allowsWithheldFee: route.program == SolanaPrograms.token2022
        )
        guard let payment = SolanaTokenMovement.verified(
            actions: actions, accounts: accounts, meta: meta, asset: token,
            associatedProgram: SolanaPrograms.associated, instructionOffset: offset
        ), payment.sender == address || payment.recipient == address,
            SolanaWire.decode(payment.sender) != nil, SolanaWire.decode(payment.recipient) != nil,
            SolanaWire.decode(payment.destination) != nil else { return nil }
        if actions.first?["programId"] as? String == SolanaPrograms.associated {
            guard let expected = try? SolanaTokenPayment(token: route, sender: payment.sender, recipient: payment.recipient),
                  expected.destination == payment.destination else { return nil }
        }
        let incoming = payment.recipient == address
        // The issuer can withhold a part, so the recipient sees what arrived.
        return TokenPayment(
            asset: route.asset, units: incoming ? payment.credit : payment.debit, decimals: Int(route.decimals),
            direction: incoming ? .incoming : .outgoing, peer: incoming ? payment.sender : payment.recipient,
            indexedAccounts: incoming ? [payment.destination] : payment.sources
        )
    }

    /// The token of a checked transfer. A token of the catalog must match it.
    private static func token(_ mint: String, action: [String: Any]?, fields: [String: Any]) -> SolanaToken? {
        guard SolanaWire.decode(mint) != nil, let program = action?["programId"] as? String, SolanaPrograms.isToken(program),
              let amount = fields["tokenAmount"] as? [String: Any], let digits = try? solanaInteger(amount["decimals"]),
              let decimals = UInt8(exactly: digits) else { return nil }
        let token = SolanaToken(mint: mint, program: program, decimals: decimals)
        if let listed = try? SolanaToken(asset: token.asset), listed != token { return nil }
        return token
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
              let ix = instructions.last,
              let parsed = ix["parsed"] as? [String: Any], parsed["type"] as? String == "transferChecked",
              let info = parsed["info"] as? [String: Any], let owner = info["authority"] as? String,
              let mint = info["mint"] as? String, let token = token(mint, action: ix, fields: info), let source = info["source"] as? String,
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
                      row["programId"] == nil || row["programId"] as? String == token.program else { return nil }
                if index == sourcePos, wallet != owner { return nil }
                if index == pos {
                    guard recipient == nil || recipient == wallet else { return nil }
                    recipient = wallet
                }
            }
        }
        guard let recipient, owner == address || recipient == address,
              let payment = try? SolanaTokenPayment(token: token, sender: owner, recipient: recipient),
              payment.source == source, payment.destination == destination else { return nil }
        let direction: ActivityDirection = owner == recipient ? .selfTransfer : owner == address ? .outgoing : .incoming
        return TokenPayment(
            asset: token.asset, units: units, decimals: Int(payment.decimals),
            direction: direction, peer: owner == address ? recipient : owner,
            indexedAccounts: [owner == address ? source : destination]
        )
    }
}
