import BigInt
import Foundation
import WalletCore

/// What this Mac last read about one token of an account. It keeps a held token
/// on screen, and payable, while the services that list tokens do not answer.
struct TokenRecord: Codable, Equatable, Sendable {
    let key: String
    var name: String
    /// Empty when the token has no readable name.
    var symbol: String
    var decimals: Int
    var trust: AssetTrust
    /// The Solana program that runs the mint.
    var program: String? = nil
    /// The accounts that hold the token: SPL token accounts or the jetton wallet.
    var accounts: [String]
    var units: String
    /// What can be sent; the rest is frozen or locked.
    var transferable: String
    /// The shown amount is the units times this, for tokens that say so.
    var factor: Double? = nil
    var readAt: Date

    /// Everything except the time, which alone is no reason to write the file.
    func sameAmounts(as other: TokenRecord) -> Bool {
        var other = other
        other.readAt = readAt
        return self == other
    }

    func balance(on chain: ChainID, isCurrent: Bool) throws -> AssetBalance {
        guard let total = BigUInt(units), let free = BigUInt(transferable), free <= total else { throw WalletError.storage("Invalid token record.") }
        func shown(_ units: BigUInt) -> BigUInt {
            guard let factor, factor != 1, let value = BigUInt(exactly: (Double(units) * factor).rounded(.down)) else { return units }
            return value
        }
        let whole = shown(total), spendable = min(shown(free), whole)
        return try AssetBalance(assetID: AssetID(chainID: chain, key: key), total: NetworkServices.amount(whole, decimals: decimals),
                                transferable: NetworkServices.amount(spendable, decimals: decimals),
                                locked: NetworkServices.amount(whole - spendable, decimals: decimals), updatedAt: readAt, isCurrent: isCurrent)
    }
}

/// Names come from whoever made the token. Keep only what can be shown safely.
enum TokenLabel {
    static func clean(_ text: String, limit: Int) -> String {
        let visible = text.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator: return scalar == " "
            default: return true
            }
        }
        let words = String(String.UnicodeScalarView(visible)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(words.prefix(limit)).trimmingCharacters(in: .whitespaces)
    }

    /// The symbol for places that show no warning beside it. One that copies a well-known symbol says that it is not verified.
    static func symbol(_ text: String, address: String, trust: AssetTrust) -> String {
        let symbol = clean(text, limit: 12)
        if symbol.isEmpty { return short(address) }
        let plain = symbol.uppercased().replacingOccurrences(of: "₮", with: "T").filter { $0.isLetter || $0.isNumber }
        return trust != .verified && ["TON", "TONCOIN", "GRAM", "SOL", "BTC", "ETH", "USDT", "USDC", "USD"].contains(plain) ? symbol + " (unverified)" : symbol
    }

    /// The head and tail of an address, for a token without a readable symbol.
    static func short(_ address: String) -> String {
        address.count > 10 ? address.prefix(4) + "…" + address.suffix(4) : address
    }
}

extension EngineStore {
    private static let tokenFile = "tokens.json"
    /// Records by network and account address, so they follow the account and not one wallet entry.
    typealias TokenBook = [String: [String: [TokenRecord]]]

    private func tokenBook() -> TokenBook {
        if let tokens { return tokens }
        // Losing this file costs only the last known amounts.
        let book = (try? files.read(TokenBook.self, Self.tokenFile)) ?? [:]
        tokens = book
        return book
    }

    func tokenRecords(of address: String, on chain: ChainID) -> [TokenRecord] {
        tokenBook()[chain.rawValue]?[address] ?? []
    }

    func saveTokens(_ records: [TokenRecord], of address: String, on chain: ChainID) {
        var book = tokenBook()
        let old = book[chain.rawValue]?[address] ?? []
        guard records.count != old.count || zip(records, old).contains(where: { !$0.sameAmounts(as: $1) || $0.readAt.timeIntervalSince($1.readAt) > 600 }) else { return }
        book[chain.rawValue, default: [:]][address] = records.isEmpty ? nil : records
        tokens = book
        try? files.write(book, Self.tokenFile)
    }

    /// Forgets the accounts that no wallet on this Mac uses any more. An account
    /// whose address cannot be worked out while locked goes too.
    func forgetUnusedTokens() {
        guard !tokenBook().isEmpty else { return }
        let remaining = (try? wallets()) ?? []
        let used = tokenBook().keys.reduce(into: [String: Set<String>]()) { result, chain in
            result[chain] = Set(remaining.compactMap { try? address(of: $0.id, on: ChainID(chain)) })
        }
        let book = tokenBook().reduce(into: TokenBook()) { result, entry in
            result[entry.key] = entry.value.filter { used[entry.key]?.contains($0.key) == true }
        }
        tokens = book
        try? files.write(book, Self.tokenFile)
    }
}

extension NetworkServices: HeldTokenServicing {
    nonisolated var heldTokenChains: Set<ChainID> { [.solanaMainnet, TonNetwork.mainnet.chainID] }

    func heldTokens(of walletID: WalletID, on chainID: ChainID) async -> HeldTokens {
        let listed = await Catalog().assets().filter { $0.chainID == chainID && !$0.id.isNative }
        do {
            guard heldTokenChains.contains(chainID) else { throw WalletError.unsupportedChain }
            let address = try await store.address(of: walletID, on: chainID)
            return chainID == .solanaMainnet ? await solanaHeldTokens(address, listed: listed) : await tonHeldTokens(address, listed: listed)
        } catch {
            return HeldTokens(assets: listed, balances: [:], problem: error as? WalletError ?? .network("Could not read the tokens of this account."))
        }
    }

    /// The token as the catalog or the last reading of this account describes it.
    func token(_ asset: AssetID, of address: String) async throws -> TokenRecord {
        if let listed = try Catalog.chain(asset.chainID).assets.first(where: { $0.key == asset.key }) {
            return TokenRecord(key: listed.key, name: listed.name, symbol: listed.symbol, decimals: listed.decimals, trust: .verified,
                               program: asset.key.hasPrefix("spl:") ? SolanaPrograms.token : nil, accounts: [], units: "0", transferable: "0", readAt: .distantPast)
        }
        guard let record = await store.tokenRecords(of: address, on: asset.chainID).first(where: { $0.key == asset.key }) else {
            throw WalletError.unsupportedAsset
        }
        return record
    }

    /// The symbol for Activity of a token that no catalog lists.
    func heldSymbol(_ asset: AssetID, of address: String) async throws -> String? {
        guard heldTokenChains.contains(asset.chainID), try !Catalog.chain(asset.chainID).assets.contains(where: { $0.key == asset.key }) else { return nil }
        let record = try await token(asset, of: address)
        let place = TonJetton.master(asset).map(TonJetton.shown) ?? String(asset.key.dropFirst(4))
        return TokenLabel.symbol(record.symbol, address: place, trust: record.trust)
    }

    /// Puts the catalog's tokens first, then verified ones, then those only the chain names.
    static func listing(_ records: [(record: TokenRecord, isCurrent: Bool)], listed: [Asset], on chain: ChainID,
                        describe: (TokenRecord) -> Asset) -> (assets: [Asset], balances: [AssetID: AssetBalance]) {
        let known = Set(listed.map(\.id))
        var balances: [AssetID: AssetBalance] = [:]
        var found: [Asset] = []
        for (record, isCurrent) in records {
            guard let balance = try? record.balance(on: chain, isCurrent: isCurrent) else { continue }
            balances[balance.assetID] = balance
            if !known.contains(balance.assetID) { found.append(describe(record)) }
        }
        let order: [AssetTrust] = [.verified, .unverified, .flagged]
        found.sort { left, right in
            let places = (order.firstIndex(of: left.trust) ?? 0, order.firstIndex(of: right.trust) ?? 0)
            if places.0 != places.1 { return places.0 < places.1 }
            let names = left.symbol.lowercased().compare(right.symbol.lowercased())
            return names == .orderedSame ? left.id.key < right.id.key : names == .orderedAscending
        }
        return (listed + found, balances)
    }
}
