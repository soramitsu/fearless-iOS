import Foundation
import WalletCore

/// Public token metadata. The upstream "icon" field is deliberately omitted from the model.
struct PolkaswapListing: Codable {
    let address, symbol, name: String
    let decimals: Int

    func token() throws -> PolkaswapAsset {
        guard !symbol.isEmpty, !name.isEmpty,
              let token = PolkaswapAsset(id: address, symbol: symbol, name: name, decimals: decimals)
        else { throw WalletError.network("Invalid token in the Polkaswap whitelist.") }
        return token
    }
}

struct SoraRegistrySnapshot: Codable {
    let genesis, block: String
    let height: UInt64
    // A new shipped whitelist supersedes a cache produced by an older app.
    let baseline: String
    let assets: [PolkaswapListing]
}

struct SoraAssetRegistry {
    static let whitelistURL = URL(string: "https://raw.githubusercontent.com/sora-xor/polkaswap-token-whitelist-config/master/whitelist.json")!
    static let bundledRevision = "aac95ad873dce1797ff018ffc537afcc08569cab"
    let tokens: [PolkaswapAsset]
    let byWalletID: [AssetID: PolkaswapAsset]
    let height: UInt64

    init(_ snapshot: SoraRegistrySnapshot) throws {
        guard snapshot.genesis == "0x" + ChainID.soraMainnet.rawValue, snapshot.baseline == Self.bundledRevision,
              snapshot.block.hasPrefix("0x"), snapshot.block.utf8.count == 66, snapshot.block.dropFirst(2).allSatisfy(\.isHexDigit)
        else { throw WalletError.network("Unexpected Polkaswap whitelist snapshot.") }
        let rows = try snapshot.assets.map { try $0.token() }
        var indexed: [AssetID: PolkaswapAsset] = [:]
        for row in rows {
            guard indexed.updateValue(row, forKey: row.assetID) == nil else { throw WalletError.network("Duplicate Polkaswap asset ID.") }
        }
        guard let xor = indexed[.native(.soraMainnet)], xor.decimals == 18, xor.symbol == "XOR" else {
            throw WalletError.network("The whitelist has no valid native XOR asset.")
        }
        let seedIDs = PolkaswapAsset.builtIns.map(\.assetID)
        tokens = seedIDs.compactMap { indexed[$0] } + rows.filter { !seedIDs.contains($0.assetID) }.sorted {
            ($0.symbol.lowercased(), $0.name.lowercased(), $0.id) < ($1.symbol.lowercased(), $1.name.lowercased(), $1.id)
        }
        byWalletID = indexed
        height = snapshot.height
    }

    private init() {
        tokens = []
        byWalletID = [:]
        height = 0
    }

    static let bundled: Self = {
        guard let url = Bundle.module.url(forResource: "polkaswap-whitelist", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let registry = try? Self(JSONDecoder().decode(SoraRegistrySnapshot.self, from: data)) else {
            return Self()
        }
        return registry
    }()
}

extension EngineStore {
    func savedSoraRegistry() -> SoraAssetRegistry? {
        guard let snapshot = try? files.read(SoraRegistrySnapshot.self, "polkaswap-whitelist-v1.json") else { return nil }
        return try? SoraAssetRegistry(snapshot)
    }

    func saveSoraRegistry(_ snapshot: SoraRegistrySnapshot) throws {
        try files.write(snapshot, "polkaswap-whitelist-v1.json")
    }
}

extension NetworkServices {
    func catalogRegistry() async -> SoraAssetRegistry {
        if let soraRegistry { return soraRegistry }
        let bundled = SoraAssetRegistry.bundled
        let saved = await store.savedSoraRegistry()
        if let soraRegistry { return soraRegistry }
        let registry = saved.flatMap { $0.height >= bundled.height ? $0 : nil } ?? bundled
        soraRegistry = registry
        return registry
    }

    func cachedAssets() async -> [PolkaswapAsset] { await catalogRegistry().tokens }

    private func publicWhitelist(refresh: Bool) async throws -> [PolkaswapListing] {
        let url = SoraAssetRegistry.whitelistURL
        let request = URLRequest(url: url, cachePolicy: refresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy, timeoutInterval: 15)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url else {
            throw WalletError.network("Could not load Polkaswap’s public token whitelist.")
        }
        let list = try JSONDecoder().decode([PolkaswapListing].self, from: data)
        let ids = try list.map { try $0.token().id }
        guard Set(ids).count == ids.count else { throw WalletError.network("Duplicate ID in Polkaswap’s public whitelist.") }
        return list
    }

    func assets(refresh: Bool) async throws -> [PolkaswapAsset] {
        if !refresh, soraRegistryUntil > .now, let soraRegistry { return soraRegistry.tokens }
        if let soraRegistryTask { return try await soraRegistryTask.value.tokens }
        let task = Task { () throws -> SoraAssetRegistry in
            async let whitelist = publicWhitelist(refresh: refresh)
            let block = try await blockHash(.soraMainnet)
            let header = try await rpc(.soraMainnet, "chain_getHeader", [block]) as? [String: Any]
            guard let value = header?["number"], let height = try UInt64(exactly: Self.quantity(value)) else {
                throw WalletError.network("Missing finalized SORA block height.")
            }
            async let infoReply = rpc(.soraMainnet, "assets_listAssetInfos", [block])
            async let idsReply = rpc(.soraMainnet, "assets_listAssetIds", [block])
            guard let infos = try await infoReply as? [[String: Any]], let ids = try await idsReply as? [String] else {
                throw WalletError.network("Missing SORA asset registry.")
            }
            var registered: [String: Int] = [:]
            for row in infos {
                guard let id = row["asset_id"] as? String, let precision = row["precision"] as? String,
                      let decimals = Int(precision), registered.updateValue(decimals, forKey: id.lowercased()) == nil
                else { throw WalletError.network("Invalid SORA registry entry.") }
            }
            guard ids.count == registered.count, Set(ids.map { $0.lowercased() }) == Set(registered.keys) else {
                throw WalletError.network("The node returned an incomplete SORA asset registry.")
            }
            let listed = try await whitelist.filter { registered[$0.address.lowercased()] == $0.decimals }
            let snapshot = SoraRegistrySnapshot(genesis: "0x" + ChainID.soraMainnet.rawValue, block: block, height: height,
                                                baseline: SoraAssetRegistry.bundledRevision, assets: listed)
            let registry = try SoraAssetRegistry(snapshot)
            guard registry.height >= (await catalogRegistry()).height else { throw WalletError.network("The SORA node is behind the saved whitelist.") }
            try? await store.saveSoraRegistry(snapshot)
            soraRegistry = registry
            soraRegistryUntil = .now.advanced(by: .seconds(300))
            return registry
        }
        soraRegistryTask = task
        defer { soraRegistryTask = nil }
        return try await task.value.tokens
    }

    func verifyAsset(_ token: PolkaswapAsset, at block: String) async throws {
        guard await catalogRegistry().byWalletID[token.assetID] == token else {
            throw WalletError.unknown("This token is outside the current Polkaswap whitelist or its details changed. Refresh the token list.")
        }
        // Display labels come from Polkaswap and can differ from the labels used by the issuer.
        let row = try await rpc(.soraMainnet, "assets_getAssetInfo", [token.id, block]) as? [String: Any]
        guard (row?["asset_id"] as? String)?.lowercased() == token.id, let value = row?["precision"] as? String,
              Int(value) == token.decimals else {
            throw WalletError.unknown("This token’s SORA registration or precision changed. Refresh the token list.")
        }
    }
}
