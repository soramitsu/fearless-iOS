import Foundation
import IrohaCrypto
import SSFUtils
import WalletCore

extension Funds {
    static func soraToken(_ record: JSON?) throws -> Funds {
        guard let record else { return Funds(free: 0, total: 0, transferable: 0, minimum: 0, exists: false) }
        let free = try SubstrateRuntime.number(record["free"])
        let frozen = try SubstrateRuntime.number(record["frozen"])
        let reserved = try SubstrateRuntime.number(record["reserved"])
        return Funds(free: free, total: free + reserved, transferable: free > frozen ? free - frozen : 0,
                     minimum: 0, exists: true)
    }
}

extension NetworkServices {
    /// Enumerate this account’s ORML entries, then read only held tokens at the same finalized block.
    /// A holder of three tokens incurs one page and one value query even if thousands are registered.
    func accountTokenBalances(_ ids: Set<AssetID>, wallet: WalletID, registry: SoraAssetRegistry?,
                              context: Task<BlockContext, Error>?) async -> [AssetID: Result<AssetBalance, WalletError>] {
        guard !ids.isEmpty, let registry, let context else { return [:] }
        do {
            let address = try await store.address(of: wallet, on: .soraMainnet)
            guard let prefix = try Catalog.chain(.soraMainnet).prefix else { throw WalletError.unsupportedChain }
            let account = try SS58AddressFactory().accountId(fromAddress: address, type: prefix)
            let ctx = try await context.value
            let held = try await heldSoraFunds(account: account, context: ctx, registry: registry, requested: ids)
            var result: [AssetID: Result<AssetBalance, WalletError>] = [:]
            for id in ids {
                guard let token = registry.byWalletID[id] else { result[id] = .failure(.unsupportedAsset); continue }
                let funds = try held[id] ?? Funds.soraToken(nil)
                result[id] = try .success(AssetBalance(assetID: id, total: Self.amount(funds.total, decimals: token.decimals),
                                          transferable: Self.amount(funds.transferable, decimals: token.decimals),
                                          locked: Self.amount(funds.total - funds.transferable, decimals: token.decimals)))
            }
            return result
        } catch {
            let failure = error as? WalletError ?? .network("Could not read SORA token balances.")
            return Dictionary(uniqueKeysWithValues: ids.map { ($0, .failure(failure)) })
        }
    }

    private func heldSoraFunds(account: Data, context: BlockContext, registry: SoraAssetRegistry,
                               requested: Set<AssetID>) async throws -> [AssetID: Funds] {
        let rt = context.runtime
        guard let pallet = rt.metadata.modules.first(where: { $0.name == "Tokens" }), let module = pallet.storage?.prefix,
              let entry = rt.metadata.getStorageMetadata(in: "Tokens", storageName: "Accounts") else { throw WalletError.unsupportedAsset }
        let hashers = try entry.type.hashers(schemaResolver: rt.metadata.schemaResolver)
        guard hashers.count == 2 else { throw WalletError.network("Unsupported SORA token account storage.") }
        let prefix = try StorageKeyFactory().createStorageKey(moduleName: module, storageName: "Accounts", key: account,
                                                              hasher: hashers[0]).toHex(includePrefix: true)
        let valueType = try entry.type.typeName(using: rt.metadata.schemaResolver)
        var byKey: [String: AssetID] = [:]
        for id in requested {
            if let token = registry.byWalletID[id] { byKey[try prefix + hashers[1].hash(data: token.currencyID).toHex()] = id }
        }
        let count = 128
        var cursor: String?
        var funds: [AssetID: Funds] = [:]
        repeat {
            try Task.checkCancellation()
            let params: [Any] = [prefix, count, cursor as Any? ?? NSNull(), context.block]
            guard let page = try await rpc(.soraMainnet, "state_getKeysPaged", params) as? [String], page.count <= count else {
                throw WalletError.network("Invalid SORA token account page.")
            }
            var wanted: [String] = []
            for key in page {
                guard key.hasPrefix(prefix), key > (cursor ?? prefix) else { throw WalletError.network("Invalid SORA balance cursor.") }
                cursor = key
                if byKey[key] != nil { wanted.append(key) }
            }
            if !wanted.isEmpty {
                guard let sets = try await rpc(.soraMainnet, "state_queryStorageAt", [wanted, context.block]) as? [[String: Any]],
                      sets.count == 1, sets[0]["block"] as? String == context.block,
                      let changes = sets[0]["changes"] as? [[String]] else { throw WalletError.network("Invalid SORA balance response.") }
                var pending = Set(wanted)
                for change in changes {
                    guard change.count == 2, pending.remove(change[0]) != nil, let id = byKey[change[0]] else {
                        throw WalletError.network("Unexpected SORA balance key.")
                    }
                    funds[id] = try Funds.soraToken(rt.decode(Data(hexStringSSF: change[1]), type: valueType))
                }
                guard pending.isEmpty else { throw WalletError.network("Incomplete SORA balance response.") }
            }
            if page.count < count { break }
        } while true
        return funds
    }
}
