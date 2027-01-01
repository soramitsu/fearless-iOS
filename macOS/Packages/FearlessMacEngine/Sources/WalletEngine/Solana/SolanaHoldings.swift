import BigInt
import CryptoKit
import Foundation
import WalletCore

/// The listed accounts could not be read from any node. No supplier is to blame.
struct SolanaReadFailure: Error {
    let reason: WalletError
}

/// The verified token accounts of one wallet.
struct SolanaInventory {
    /// A list of accounts is kept this long. Amounts are read again every time.
    static let listingLifetime: Duration = .seconds(120)
    let holdings: [SolanaHolding]
    let slot: UInt64?
    let isComplete: Bool
}

struct SolanaListedAccounts {
    let addresses: [String]
    let slot: UInt64?
    let isComplete: Bool
    let expires: ContinuousClock.Instant
}

/// Tokens whose address was checked against public lists on 2026-12-31. The name
/// still comes from the chain; the address is what makes the token the real one.
enum SolanaVerifiedTokens {
    struct Entry { let name, symbol, priceID: String; var isStablecoin = false }
    static let entries: [String: Entry] = [
        SolanaPrograms.wrapped: .init(name: "Wrapped SOL", symbol: "wSOL", priceID: "wrapped-solana"),
        "JUPyiwrYJFskUPiHa7hkeR8VUtAeFoSYbKedZNsDvCN": .init(name: "Jupiter", symbol: "JUP", priceID: "jupiter-exchange-solana"),
        "DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263": .init(name: "Bonk", symbol: "BONK", priceID: "bonk"),
        "2b1kV6DkPAnxd5ixfnxCpjxmKwqjjaYmCZfHsFu24GXo": .init(name: "PayPal USD", symbol: "PYUSD", priceID: "paypal-usd", isStablecoin: true),
        "USDSwr9ApdHk5bvJKMjzff41FfuX8bSxdKcR81vTwcA": .init(name: "USDS", symbol: "USDS", priceID: "usds", isStablecoin: true),
        "HzwqbKZw8HxMN6bF2yFZNrht3c2iXXzpKcFu7uBEDKtr": .init(name: "EURC", symbol: "EURC", priceID: "euro-coin", isStablecoin: true),
        "J1toso1uCk3RLmjorhTtrVwY9HJ7X8V9yYac6Y7kGCPn": .init(name: "Jito Staked SOL", symbol: "JitoSOL", priceID: "jito-staked-sol"),
        "mSoLzYCxHdYgdzU16g5QSh3i5K3z3KZK7ytfqcJm7So": .init(name: "Marinade Staked SOL", symbol: "mSOL", priceID: "msol"),
        "4k3Dyjzvzp8eMZWUXbBCjEvwSkkk59S5iCNLY3QrkX6R": .init(name: "Raydium", symbol: "RAY", priceID: "raydium"),
        "HZ1JovNiVvGrGNiiYvEozEVgZ58xaU3RKwX8eACQBCt3": .init(name: "Pyth Network", symbol: "PYTH", priceID: "pyth-network"),
        "EKpQGSJtjMFqKZ9KQanSqYXRcF8fBopzLHYxdM65zcjm": .init(name: "dogwifhat", symbol: "WIF", priceID: "dogwifcoin")
    ]

    static func asset(_ record: TokenRecord) -> Asset {
        let mint = String(record.key.dropFirst(4)), entry = entries[mint]
        return Asset(id: AssetID(chainID: .solanaMainnet, key: record.key),
                     symbol: entry?.symbol ?? (record.symbol.isEmpty ? TokenLabel.short(mint) : record.symbol),
                     name: entry?.name ?? (record.name.isEmpty ? "Unknown token" : record.name), decimals: record.decimals, kind: .spl(mint: mint),
                     priceID: entry?.priceID, isStablecoin: entry?.isStablecoin == true, trust: record.trust)
    }
}

/// The name that Metaplex keeps for a mint in an account of its own.
enum SolanaMetadata {
    static let program = "metaqbxxUerdq28cj1RbAWkYQm3ybzjb6a8bt518x1s"
    static let readLength = 128

    static func address(of mint: String) throws -> String {
        guard let program = SolanaWire.decode(program), let mint = SolanaWire.decode(mint) else { throw SolanaSwapError.accounts }
        return try SolanaSwapPlan.derived(seeds: Data("metadata".utf8) + program + mint, program: program)
    }

    static func label(_ row: SolanaChainAccount?, mint: String) -> (name: String, symbol: String)? {
        guard let row, row.program == program, row.bytes.first == 4, row.key(at: 33) == mint else { return nil }
        var offset = 65
        func text() -> String? {
            guard offset + 4 <= row.bytes.count else { return nil }
            let length = (0..<4).reduce(0) { $0 | Int(row.bytes[offset + $1]) << (8 * $1) }
            let end = offset + 4 + length
            guard length <= 64, end <= row.bytes.count else { return nil }
            defer { offset = end }
            return String(data: row.bytes.subdata(in: offset + 4..<end), encoding: .utf8)
        }
        guard let name = text(), let symbol = text() else { return nil }
        return (name, symbol)
    }
}

extension NetworkServices {
    /// Reads these accounts now and checks each against the wallet. Nil for one that does not exist.
    private func holdings(_ addresses: [String], owner: String, slot: UInt64?) async throws -> [String: SolanaHolding] {
        let rows: [String: SolanaChainAccount]
        do { rows = try await accountData(addresses, length: SolanaExtensions.base + 1, minContextSlot: slot) }
        catch is CancellationError { throw CancellationError() }
        catch { throw SolanaReadFailure(reason: error as? WalletError ?? .network("Could not read the Solana token accounts.")) }
        return try rows.reduce(into: [:]) { result, row in
            guard let holding = SolanaHolding(row.value, address: row.key), holding.owner == owner else {
                throw WalletError.network("A listed Solana token account belongs to someone else.")
            }
            result[row.key] = holding
        }
    }

    /// Every token account of the wallet. Overlapping requests share one reading.
    func solanaInventory(_ owner: String) async throws -> SolanaInventory {
        if let running = solanaInventoryTasks[owner] { return try await running.value }
        let task = Task { try await readSolanaInventory(owner) }
        solanaInventoryTasks[owner] = task
        defer { solanaInventoryTasks[owner] = nil }
        return try await task.value
    }

    private func readSolanaInventory(_ owner: String) async throws -> SolanaInventory {
        if let listed = solanaListed[owner], listed.expires > .now,
           let found = try? await holdings(listed.addresses, owner: owner, slot: listed.slot), found.count == listed.addresses.count {
            return SolanaInventory(holdings: listed.addresses.compactMap { found[$0] }, slot: listed.slot, isComplete: listed.isComplete)
        }
        // A closed account makes the kept list outdated.
        solanaListed[owner] = nil
        return try await solanaListing(of: owner) { listing in
            var addresses = listing.addresses
            let found = try await self.holdings(addresses, owner: owner, slot: listing.slot)
            guard found.count == addresses.count else { throw WalletError.network("A listed Solana token account does not exist.") }
            var holdings = addresses.compactMap { found[$0] }
            if !listing.isComplete {
                // Look at what is known to belong to the wallet before believing that it is gone.
                let extra = try await self.expectedAccounts(owner).filter { found[$0] == nil }
                let more = try await self.holdings(extra, owner: owner, slot: nil)
                holdings += extra.compactMap { more[$0] }
                addresses += extra.filter { more[$0] != nil }
            }
            self.solanaListed[owner] = SolanaListedAccounts(addresses: addresses, slot: listing.slot, isComplete: listing.isComplete,
                                                            expires: .now.advanced(by: SolanaInventory.listingLifetime))
            return SolanaInventory(holdings: holdings, slot: listing.slot, isComplete: listing.isComplete)
        }
    }

    /// Accounts the wallet is known or likely to have: those read before, and the
    /// associated accounts of the catalog's tokens and of every token held before.
    private func expectedAccounts(_ owner: String) async throws -> [String] {
        let records = await store.tokenRecords(of: owner, on: .solanaMainnet).filter { $0.key.hasPrefix("spl:") }
        var addresses = records.flatMap(\.accounts)
        for token in try Catalog.chain(.solanaMainnet).assets where token.key.hasPrefix("spl:") {
            addresses.append(try SolanaSwapPlan.associated(owner, mint: String(token.key.dropFirst(4)), token: SolanaPrograms.token))
        }
        for record in records {
            if let program = record.program { addresses.append(try SolanaSwapPlan.associated(owner, mint: String(record.key.dropFirst(4)), token: program)) }
        }
        var seen = Set<String>()
        return addresses.filter { seen.insert($0).inserted }
    }

    /// A new payment or a manual change can open or close accounts.
    func forgetSolanaListing(of owner: String) { solanaListed[owner] = nil }

    func solanaHeldTokens(_ owner: String, listed: [Asset]) async -> HeldTokens {
        let before = await store.tokenRecords(of: owner, on: .solanaMainnet)
        var problem: WalletError?
        var found: [SolanaHolding] = []
        var source: SolanaInventory?
        do {
            let inventory = try await solanaInventory(owner)
            source = inventory
            found = inventory.holdings
            if !inventory.isComplete { problem = .network("The full list of Solana tokens is unavailable, so some may be missing here.") }
        } catch {
            problem = (error as? SolanaReadFailure)?.reason ?? error as? WalletError ?? .network("Could not list the Solana tokens of this account.")
            // Without a list, the accounts this wallet is known to have can still be read.
            if let addresses = try? await expectedAccounts(owner), let direct = try? await holdings(addresses, owner: owner, slot: nil) {
                found = addresses.compactMap { direct[$0] }
            }
        }
        let accounts = Dictionary(grouping: found.filter { $0.units > 0 }, by: \.mint)
        let mints = await solanaMints(Array(accounts.keys))
        let now = await store.now
        var records: [(record: TokenRecord, isCurrent: Bool)] = []
        var names: [String: (name: String, symbol: String)] = [:]
        let unnamed = accounts.keys.filter { mint in
            mints[mint]?.label == nil && SolanaVerifiedTokens.entries[mint] == nil && !listed.contains { $0.id.key == "spl:" + mint } &&
                before.first { $0.key == "spl:" + mint }?.symbol.isEmpty != false
        }
        if !unnamed.isEmpty { names = await solanaNames(unnamed) }
        for (mint, holdings) in accounts {
            let key = "spl:" + mint, old = before.first { $0.key == key }
            guard let info = mints[mint], holdings.allSatisfy({ $0.program == info.program }) else {
                // The amount is known but not its decimals. Keep what was shown before.
                if let old { records.append((old, false)) }
                problem = problem ?? .network("Some Solana tokens could not be read.")
                continue
            }
            if info.isCollectible { continue }
            let total = holdings.reduce(BigUInt(0)) { $0 + BigUInt($1.units) }
            let free = holdings.filter { !$0.isFrozen }.reduce(BigUInt(0)) { $0 + BigUInt($1.units) }
            let entry = SolanaVerifiedTokens.entries[mint], catalog = listed.first { $0.id.key == key }
            let label = info.label ?? names[mint] ?? old.map { ($0.name, $0.symbol) } ?? ("", "")
            let factor = info.displayFactor(at: now)
            records.append((TokenRecord(
                key: key, name: catalog?.name ?? entry?.name ?? TokenLabel.clean(label.0, limit: 40),
                symbol: catalog?.symbol ?? entry?.symbol ?? TokenLabel.clean(label.1, limit: 12), decimals: Int(info.decimals),
                trust: catalog != nil || entry != nil ? .verified : .unverified, program: info.program,
                accounts: holdings.map(\.address).sorted(), units: String(total), transferable: String(free),
                factor: factor == 1 ? nil : factor, readAt: now
            ), true))
        }
        let current = Set(records.map(\.record.key))
        if source == nil {
            // An empty or closed account proves nothing while the list is missing.
            records += before.filter { !current.contains($0.key) }.map { ($0, false) }
        }
        await store.saveTokens(records.map(\.record).sorted { $0.key < $1.key }, of: owner, on: .solanaMainnet)
        var (assets, balances) = Self.listing(records, listed: listed, on: .solanaMainnet, describe: SolanaVerifiedTokens.asset)
        for asset in listed where balances[asset.id] == nil {
            // Zero is a statement: make it only when a complete list has no such account,
            // or when the accounts that held the token before were read and are empty.
            guard let source, source.isComplete || before.contains(where: { $0.key == asset.id.key }), mints.count == accounts.count || !accounts.keys.contains(String(asset.id.key.dropFirst(4)))
            else { continue }
            balances[asset.id] = AssetBalance(assetID: asset.id, total: .zero(decimals: asset.decimals), transferable: .zero(decimals: asset.decimals),
                                              locked: .zero(decimals: asset.decimals), updatedAt: now)
        }
        if balances.count < listed.count, problem == nil { problem = .network("Some Solana tokens could not be read.") }
        assets.removeAll { asset in balances[asset.id] == nil && !listed.contains { $0.id == asset.id } }
        return HeldTokens(assets: assets, balances: balances, problem: problem)
    }

    /// Decimals and rules of these mints. The rules of a token can change, so they are kept only briefly.
    func solanaMints(_ mints: [String]) async -> [String: SolanaMint] {
        solanaMintCache = solanaMintCache.filter { $0.value.expires > .now }
        let missing = mints.filter { solanaMintCache[$0] == nil }.sorted()
        if !missing.isEmpty, let rows = try? await accountData(missing, length: SolanaMint.readLength) {
            for (address, row) in rows {
                if let mint = SolanaMint(row) { solanaMintCache[address] = (mint, .now.advanced(by: .seconds(600))) }
            }
        }
        return mints.reduce(into: [:]) { $0[$1] = solanaMintCache[$1]?.mint }
    }

    private func solanaNames(_ mints: [String]) async -> [String: (name: String, symbol: String)] {
        let addresses = await Task.detached { mints.reduce(into: [String: String]()) { $0[$1] = try? SolanaMetadata.address(of: $1) } }.value
        guard let rows = try? await accountData(Array(addresses.values), length: SolanaMetadata.readLength) else { return [:] }
        return addresses.reduce(into: [:]) { $0[$1.key] = SolanaMetadata.label(rows[$1.value], mint: $1.key) }
    }
}
