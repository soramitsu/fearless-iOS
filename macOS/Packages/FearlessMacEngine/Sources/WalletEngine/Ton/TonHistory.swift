import BigInt
import Foundation
import TonSwift
import WalletCore

/// One trace as TonAPI tells it from the account's side. It covers every token, also those
/// that arrive without a message to the wallet itself.
struct TonEvent: Decodable {
    /// TonAPI writes amounts as numbers in some actions and as text in others.
    struct Units: Decodable {
        let value: BigUInt
        init(from decoder: Decoder) throws {
            let field = try decoder.singleValueContainer()
            if let number = try? field.decode(UInt64.self) { value = BigUInt(number); return }
            guard let number = try BigUInt(field.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: field, debugDescription: "Not an amount")
            }
            value = number
        }
    }

    struct Refund: Decodable {}
    struct Detail: Decodable {
        let sender, recipient, executor, contract, user_wallet: TonNode.Party?
        let amount, ton_attached, ton_in, ton_out, amount_in, amount_out: Units?
        let comment: String?
        let jetton, jetton_master_in, jetton_master_out: TonJetton?
        let refund: Refund?
    }

    struct Action: Decodable {
        struct Preview: Decodable { let name: String? }
        struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue _: Int) { nil }
        }
        let type: String
        let isDone: Bool
        let title: String?
        let detail: Detail?

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            type = try fields.decode(String.self, forKey: Key(stringValue: "type"))
            isDone = try fields.decode(String.self, forKey: Key(stringValue: "status")) == "ok"
            title = (try? fields.decode(Preview.self, forKey: Key(stringValue: "simple_preview")))?.name
            detail = try? fields.decode(Detail.self, forKey: Key(stringValue: type))
        }
    }

    let event_id: String
    let timestamp, lt: Int64
    let is_scam, in_progress: Bool
    /// TON that the account lost (below zero) or gained besides the amounts in the actions.
    let extra: Int64?
    let ext_msg_hash: String?
    let actions: [Lossy<Action>]
}

extension TonNode {
    /// The next page of the account's events, one row for each payment in them.
    func history(_ chain: Catalog.Network, wallet: WalletID, address: String, assets: Set<AssetID>? = nil,
                 after: HistoryBoundary?, limit: Int) async throws -> HistoryBatch {
        struct Page: Decodable { let events: [TonEvent] }
        let raw = try TonTransferTransactionBuilder.tonConnectAddress(address).raw
        let count = min(50, max(1, limit)), asked = min(100, count + 10)
        var query = [URLQueryItem(name: "limit", value: String(asked)), URLQueryItem(name: "subject_only", value: "true")]
        // A page can end inside an event, so its position names the event and the last row shown of it.
        var last: (event: String, row: Int)?
        var newest = Int64.max
        if let after, let lt = after.block, lt > 0, lt < Int64.max {
            newest = lt
            query.append(URLQueryItem(name: "before_lt", value: String(lt + 1)))
            let parts = after.id.split(separator: "#")
            if parts.count == 2, let row = Int(parts[1]) { last = (String(parts[0]), row) }
        }
        let page = try JSONDecoder().decode(Page.self, from: await fetch("accounts/" + raw + "/events", query: query))
        var rows: [HistoryRow] = [], seen = Set<String>()
        // Payments that start on different accounts in one block can share a position (seen on 2026-12-31).
        // Those in front of the last event shown were shown too.
        var isRepeat = page.events.contains { $0.event_id == last?.event }
        for event in page.events {
            guard event.lt > 0, event.lt <= newest, seen.insert(event.event_id).inserted, event.timestamp > 0, Self.isHash(event.event_id),
                  event.ext_msg_hash.map(Self.isHash) != false else {
                throw WalletError.network("TonAPI returned inconsistent transaction history.")
            }
            newest = event.lt
            let isLast = event.event_id == last?.event
            if isRepeat, !isLast { continue }
            isRepeat = false
            let items = try items(of: event, chain: chain, wallet: wallet, raw: raw)
            for index in 0..<max(1, items.count) where !isLast || index > last?.row ?? -1 {
                let item = items.indices.contains(index) ? items[index] : nil
                rows.append(HistoryRow(key: HistoryBoundary(timestamp: event.timestamp, id: event.event_id + "#" + String(index), block: event.lt),
                                       item: item.flatMap { assets?.contains($0.assetID) == false ? nil : $0 }))
            }
        }
        let isFull = page.events.count >= asked
        // More events than one answer holds share this position. Go on below it rather than ask the same again.
        if rows.isEmpty, isFull, let after, newest > 1 {
            return try await history(chain, wallet: wallet, address: address, assets: assets,
                                     after: HistoryBoundary(timestamp: after.timestamp, id: "", block: newest - 1), limit: limit)
        }
        return HistoryBatch(rows: Array(rows.prefix(count)), hasMore: rows.count > count || isFull)
    }

    private static func isHash(_ text: String) -> Bool { text.count == 64 && text.allSatisfy(\.isHexDigit) }

    private func items(of event: TonEvent, chain: Catalog.Network, wallet: WalletID, raw: String) throws -> [ActivityItem] {
        let actions = event.actions.compactMap(\.value)
        let isOwn = actions.contains { action in
            [action.detail?.sender, action.detail?.executor, action.detail?.user_wallet].contains { $0?.address == raw }
        }
        // A payment of this wallet is known by the message that it signed.
        let hash = isOwn ? event.ext_msg_hash ?? event.event_id : event.event_id
        var items: [ActivityItem] = []
        func add(_ asset: AssetID, _ direction: ActivityDirection, _ units: BigUInt, decimals: Int, other: Party?, done: Bool, title: String? = nil,
                 symbol: String? = nil, comment: String? = nil) throws {
            let peer = try other.map { try TonSwift.Address.parse(raw: $0.address).toString(testOnly: network == .testnet, bounceable: false) }
            let spent = event.extra.map { $0 < 0 ? BigUInt($0.magnitude) : 0 }
            items.append(try ActivityItem(
                id: chain.id.rawValue + "/" + hash + (items.isEmpty ? "" : "/" + String(items.count)), walletID: wallet, assetID: asset,
                direction: direction, counterparty: peer, amount: NetworkServices.amount(units, decimals: decimals),
                fee: isOwn && items.isEmpty ? spent.map { try NetworkServices.amount($0, decimals: 9) } : nil,
                timestamp: Date(timeIntervalSince1970: TimeInterval(event.timestamp)),
                status: event.in_progress ? .pending : done ? .success : .failed, hash: hash,
                explorerURL: chain.explorer?.transactionURL(hash: event.event_id), title: event.is_scam && !isOwn ? "Reported spam" : title,
                assetSymbol: symbol,
                // The text of a reported sender is bait more often than not.
                comment: event.is_scam && !isOwn ? nil : comment.map { TokenLabel.clean($0, limit: 300) }.flatMap { $0.isEmpty ? nil : $0 }
            ))
        }
        for action in actions {
            let detail = action.detail, native = AssetID.native(chain.id)
            let isPaid = detail?.recipient?.address == raw, isPayer = detail?.sender?.address == raw
            let direction: ActivityDirection = isPaid && isPayer ? .selfTransfer : isPayer ? .outgoing : .incoming
            switch action.type {
            case "TonTransfer":
                guard isPaid || isPayer, let amount = detail?.amount?.value else { continue }
                try add(native, direction, amount, decimals: 9, other: isPayer ? detail?.recipient : detail?.sender, done: action.isDone,
                        title: detail?.refund == nil ? nil : "TON refund", comment: detail?.comment)
            case "JettonTransfer", "JettonMint", "JettonBurn":
                guard isPaid || isPayer, network == .mainnet, let jetton = detail?.jetton, jetton.isUsable, let amount = detail?.amount?.value else { continue }
                try add(AssetID(chainID: chain.id, key: TonJetton.prefix + jetton.address), direction, amount, decimals: jetton.decimals,
                        other: isPayer ? detail?.recipient : detail?.sender, done: action.isDone,
                        title: action.type == "JettonTransfer" ? nil : action.type == "JettonMint" ? "Token issued" : "Token burned",
                        symbol: jetton.label, comment: detail?.comment)
            case "JettonSwap":
                guard detail?.user_wallet?.address == raw else { continue }
                if let units = detail?.ton_in?.value, units > 0 {
                    try add(native, .outgoing, units, decimals: 9, other: nil, done: action.isDone, title: "Token swap")
                } else if let jetton = detail?.jetton_master_in, jetton.isUsable, let units = detail?.amount_in?.value {
                    try add(AssetID(chainID: chain.id, key: TonJetton.prefix + jetton.address), .outgoing, units, decimals: jetton.decimals, other: nil,
                            done: action.isDone, title: "Token swap", symbol: jetton.label)
                }
            case "SmartContractExec":
                guard detail?.executor?.address == raw else { continue }
                try add(native, .outgoing, detail?.ton_attached?.value ?? 0, decimals: 9, other: detail?.contract, done: action.isDone, title: "Contract interaction")
            default:
                // Something this version does not know, such as an NFT. Say that it happened.
                guard isOwn || isPaid else { continue }
                let name = TokenLabel.clean(action.title ?? "", limit: 40)
                try add(native, .other, 0, decimals: 9, other: nil, done: action.isDone, title: name.isEmpty ? "TON transaction" : name)
            }
        }
        return items
    }
}
