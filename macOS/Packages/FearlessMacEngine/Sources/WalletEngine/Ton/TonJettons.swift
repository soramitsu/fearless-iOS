import BigInt
import Foundation
import TonSwift
import WalletCore

/// Jettons whose master address was checked against public lists on 2026-12-31.
/// The address makes the token the real one, never its name.
enum TonVerifiedJettons {
    struct Entry { let name, symbol, priceID: String; var isStablecoin = false }
    static let tether = "0:b113a994b5024a16719f69139328eb759596c38a25f59028b146fecdc3621dfe"
    static let entries: [String: Entry] = [
        tether: .init(name: "Tether USD", symbol: "USD₮", priceID: "tether", isStablecoin: true),
        "0:2f956143c461769579baef2e32cc2d7bc18283f40d20bb03e432cd603ac33ffc": .init(name: "Notcoin", symbol: "NOT", priceID: "notcoin"),
        "0:afc49cb8786f21c87045b19ede78fc6b46c51048513f8e9a6d44060199c1bf0c": .init(name: "Dogs", symbol: "DOGS", priceID: "dogs-2"),
        "0:09f2e59dec406ab26a5259a45d7ff23ef11f3e5c7c21de0b0d2a1cbe52b76b3d": .init(name: "Hamster Kombat", symbol: "HMSTR", priceID: "hamster-kombat"),
        "0:fe72f474373e97032441bdb873f9a6d3ad10bab08e6dbc7befa5e42b695f5400": .init(name: "Catizen", symbol: "CATI", priceID: "catizen"),
        "0:086fa2a675f74347b08dd4606a549b8fdb98829cb282bc1949d3b12fbaed9dcc": .init(name: "Ethena USDe", symbol: "USDe", priceID: "ethena-usde", isStablecoin: true),
        "0:3690254dc15b2297610cda60744a45f2b710aa4234b89adb630e99d79b01bd4f": .init(name: "STON", symbol: "STON", priceID: "ston-2"),
        "0:bdf3fa8098d129b54b4f73b5bac5d1e1fd91eb054169c3916dfc8ccd536d1000": .init(name: "Tonstakers TON", symbol: "tsTON", priceID: "tonstakers"),
        "0:cd872fa7c5816052acdf5332260443faec9aacc8c21cca4d92e7f47034d11892": .init(name: "bemo Staked TON", symbol: "stTON", priceID: "bemo-staked-ton"),
        "0:78cd9bac1ec6d4daf5533ea8e19689083a8899844742313ef4dc2584ce14cea3": .init(name: "X Empire", symbol: "X", priceID: "x-empire"),
        "0:78db4c90b19a1b19ccb45580df48a1e91b6410970fa3d5ffed3eed49e3cf08ff": .init(name: "Not Pixel", symbol: "PX", priceID: "not-pixel"),
        "0:5a0a05303a873a80708d967fe82736f4995b3bf581bbc18a1abe1fa8d48b5a9d": .init(name: "Utya", symbol: "UTYA", priceID: "utya"),
        "0:59fdc69f3f20ebe4a513b3468dc61d194c3864a4464e3662c903648d1a52e6e0": .init(name: "Resistance Dog", symbol: "REDO", priceID: "resistance-dog"),
        "0:b8ef4f77a17e5785bd31ba4da50abd91852f2b8febee97ad6ee16d941f939198": .init(name: "Grm", symbol: "GRM", priceID: "gram-2")
    ]

    static func asset(_ record: TokenRecord) -> Asset {
        let master = String(record.key.dropFirst(7)), entry = entries[master]
        return Asset(id: AssetID(chainID: TonNetwork.mainnet.chainID, key: record.key),
                     symbol: entry?.symbol ?? (record.symbol.isEmpty ? TonJetton.short(master) : record.symbol),
                     name: entry?.name ?? (record.name.isEmpty ? "Unknown token" : record.name), decimals: record.decimals, kind: .jetton(master: master),
                     priceID: entry?.priceID, isStablecoin: entry?.isStablecoin == true, trust: record.trust)
    }
}

/// One jetton as TonAPI describes it. Its labels for how far a token is known are open-ended,
/// so any label that is not known here means that the token is not verified.
struct TonJetton: Decodable {
    let address, name, symbol: String
    let decimals: Int
    let verification: String?

    static let prefix = "jetton:"
    static func master(_ asset: AssetID) -> String? {
        asset.chainID == TonNetwork.mainnet.chainID && asset.key.hasPrefix(prefix) ? String(asset.key.dropFirst(prefix.count)) : nil
    }

    /// The form of a contract address that users see and paste.
    static func shown(_ raw: String) -> String { (try? TonSwift.Address.parse(raw: raw).toString(testOnly: false, bounceable: true)) ?? raw }
    static func short(_ raw: String) -> String { TokenLabel.short(shown(raw)) }

    static func trust(_ label: String?, master: String) -> AssetTrust {
        if TonVerifiedJettons.entries[master] != nil { return .verified }
        switch label {
        case "whitelist": return .verified
        case "blacklist": return .flagged
        default: return .unverified
        }
    }

    var isUsable: Bool { (0...255).contains(decimals) && (try? TonSwift.Address.parse(raw: address).toRaw()) == address }
    var trust: AssetTrust { Self.trust(verification, master: address) }
    var label: String {
        if let entry = TonVerifiedJettons.entries[address] { return entry.symbol }
        return TokenLabel.symbol(symbol, address: Self.shown(address), trust: trust)
    }
}

struct TonJettonHolding: Decodable {
    struct Wallet: Decodable { let address: String; let is_scam: Bool? }
    let balance: String
    let wallet_address: Wallet
    let jetton: TonJetton

    func record(at now: Date) -> TokenRecord? {
        guard let units = BigUInt(balance), jetton.isUsable, (try? TonSwift.Address.parse(raw: wallet_address.address)) != nil else { return nil }
        let entry = TonVerifiedJettons.entries[jetton.address]
        return TokenRecord(key: TonJetton.prefix + jetton.address, name: entry?.name ?? TokenLabel.clean(jetton.name, limit: 40),
                           symbol: entry?.symbol ?? TokenLabel.clean(jetton.symbol, limit: 12), decimals: jetton.decimals,
                           trust: wallet_address.is_scam == true && entry == nil ? .flagged : jetton.trust, accounts: [wallet_address.address],
                           units: String(units), transferable: String(units), readAt: now)
    }
}

/// A row that cannot be read must not hide the others.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) { value = try? Value(from: decoder) }
}

extension TonNode {
    /// TonAPI returns at most this many jettons in one answer.
    private static let jettonLimit = 1000

    /// All jettons of the account, and whether the answer named every one of them.
    func jettons(_ raw: String, at now: Date) async throws -> (records: [TokenRecord], isComplete: Bool) {
        struct Page: Decodable { let balances: [Lossy<TonJettonHolding>] }
        let page = try await JSONDecoder().decode(Page.self, from: fetch("accounts/" + raw + "/jettons"))
        let records = page.balances.compactMap { $0.value?.record(at: now) }
        return (records, records.count == page.balances.count && records.count < Self.jettonLimit)
    }

    /// What the account holds of one jetton. Nil when it never had any.
    func holding(_ raw: String, master: String, maxAge: Duration = .zero) async throws -> TonJettonHolding? {
        guard let data = try await find("accounts/" + raw + "/jettons/" + master, maxAge: maxAge) else { return nil }
        let holding = try JSONDecoder().decode(TonJettonHolding.self, from: data)
        guard holding.jetton.address == master, BigUInt(holding.balance) != nil else { throw WalletError.network("TonAPI returned an unexpected token.") }
        return holding
    }

    /// The contract that holds this jetton for the account, computed by the jetton's own master contract.
    func jettonWallet(of raw: String, master: String, maxAge: Duration = .zero) async throws -> String {
        struct Answer: Decodable {
            struct Entry: Decodable { let type: String; let cell: String? }
            let success: Bool
            let exit_code: Int
            let stack: [Entry]
        }
        let data = try await fetch("blockchain/accounts/" + master + "/methods/get_wallet_address", query: [.init(name: "args", value: raw)], maxAge: maxAge)
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        guard answer.success, answer.exit_code == 0, answer.stack.count == 1, let hex = answer.stack[0].cell, let boc = try? Data(hexStringSSF: hex),
              let address: TonSwift.Address = try? TonTransferTransactionBuilder.parseBoundedBoc(boc).beginParse().loadType() else {
            throw WalletError.network("This token does not say where it is held.")
        }
        return address.toRaw()
    }

    func jettonFunds(_ address: String, master: String) async throws -> Funds {
        let units = try await BigUInt(holding(TonTransferTransactionBuilder.tonConnectAddress(address).raw, master: master)?.balance ?? "0") ?? 0
        return Funds(free: units, total: units, transferable: units, minimum: 0, exists: units > 0)
    }
}

extension NetworkServices {
    func tonNode(_ network: TonNetwork) -> TonNode {
        TonNode(network: network, session: session, gateway: store.tonGateway, pauses: tracking.tonPauses)
    }

    func tonHeldTokens(_ owner: String, listed: [Asset]) async -> HeldTokens {
        let chain = TonNetwork.mainnet.chainID, node = tonNode(.mainnet)
        let before = await store.tokenRecords(of: owner, on: chain), now = await store.now
        var problem: WalletError?
        var records: [(record: TokenRecord, isCurrent: Bool)] = []
        var isComplete = false
        do {
            let raw = try TonTransferTransactionBuilder.tonConnectAddress(owner).raw
            do {
                let found = try await node.jettons(raw, at: now)
                records = found.records.map { ($0, true) }
                isComplete = found.isComplete
            } catch {
                guard let backup = await node.indexed(raw) else { throw error }
                records = backup.jettons.compactMap { Self.record($0, before: before, at: now) }.map { ($0, true) }
                isComplete = backup.jettons_complete == true && records.count == backup.jettons.count
            }
            if !isComplete { problem = .network("The full list of TON tokens is unavailable, so some may be missing here.") }
        } catch { problem = error as? WalletError ?? .network("Could not list the TON tokens of this account.") }
        if !isComplete {
            // What is not in an incomplete list may still be there.
            let current = Set(records.map(\.record.key))
            records += before.filter { !current.contains($0.key) }.map { ($0, false) }
        }
        records.removeAll { entry in entry.record.units == "0" && !listed.contains { $0.id.key == entry.record.key } }
        await store.saveTokens(records.map(\.record).sorted { $0.key < $1.key }, of: owner, on: chain)
        var (assets, balances) = Self.listing(records, listed: listed, on: chain, describe: TonVerifiedJettons.asset)
        if isComplete {
            for asset in listed where balances[asset.id] == nil {
                let zero = TokenAmount.zero(decimals: asset.decimals)
                balances[asset.id] = AssetBalance(assetID: asset.id, total: zero, transferable: zero, locked: zero, updatedAt: now)
            }
        }
        assets.removeAll { asset in balances[asset.id] == nil && !listed.contains { $0.id == asset.id } }
        return HeldTokens(assets: assets, balances: balances, problem: problem)
    }

    /// TI gives no labels, so a token that was not seen before is unverified. Nothing is shown without its decimals.
    private static func record(_ row: TonIndexer.Balance.Jetton, before: [TokenRecord], at now: Date) -> TokenRecord? {
        guard let master = try? TonTransferTransactionBuilder.tonConnectAddress(row.master).raw,
              let wallet = try? TonTransferTransactionBuilder.tonConnectAddress(row.wallet).raw,
              let units = BigUInt(row.balance), let decimals = row.decimals, (0...255).contains(decimals) else { return nil }
        let key = TonJetton.prefix + master, old = before.first { $0.key == key }, entry = TonVerifiedJettons.entries[master]
        guard old == nil || old?.decimals == decimals else { return nil }
        let symbol = TokenLabel.clean(row.symbol ?? "", limit: 12), name = TokenLabel.clean(row.name ?? row.symbol ?? "", limit: 40)
        return TokenRecord(key: key, name: entry?.name ?? old?.name ?? name, symbol: entry?.symbol ?? old?.symbol ?? symbol, decimals: decimals,
                           trust: entry != nil ? .verified : old?.trust ?? .unverified, accounts: [wallet], units: String(units),
                           transferable: String(units), readAt: now)
    }
}
