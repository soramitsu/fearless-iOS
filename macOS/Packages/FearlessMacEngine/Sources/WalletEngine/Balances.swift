import BigInt
import Foundation
import IrohaCrypto
import SSFModels
import SSFUtils
import WalletCore

struct Funds {
    var free, total, transferable, minimum: BigUInt
    var exists: Bool
    var preserved: BigUInt {
        min(transferable, free > minimum ? free - minimum : 0)
    }

    static func system(_ account: JSON?, minimum: BigUInt) throws -> Funds {
        guard let account else { return Funds(free: 0, total: 0, transferable: 0, minimum: minimum, exists: false) }
        let free = try SubstrateRuntime.number(account["data"]?["free"])
        let reserved = try SubstrateRuntime.number(account["data"]?["reserved"])
        let frozen = try SubstrateRuntime.number(account["data"]?["frozen"])
        let providers = try SubstrateRuntime.number(account["providers"])
        let consumers = try SubstrateRuntime.number(account["consumers"])
        let floor = max(frozen > reserved ? frozen - reserved : 0, consumers > 0 && providers <= 1 ? minimum : 0)
        return Funds(
            free: free,
            total: free + reserved,
            transferable: free > floor ? free - floor : 0,
            minimum: minimum,
            exists: true
        )
    }

    static func asset(_ account: JSON?, details: JSON, frozen: JSON?, held: JSON?) throws -> Funds {
        let minimum = try SubstrateRuntime.number(details["min_balance"] ?? details["minBalance"])
        let supply = try SubstrateRuntime.number(details["supply"])
        let onHold = try held.map(SubstrateRuntime.number) ?? 0
        let freeze = try frozen.map(SubstrateRuntime.number) ?? 0
        let amount = try account.map { try SubstrateRuntime.number($0["balance"]) } ?? 0
        // pallet-assets enforces the minimum even for an expendable transfer when either
        // the holder or freezer supplies an entry. Stored zero and absent are distinct.
        let locked = freeze > onHold ? freeze - onHold : 0
        let floor = frozen == nil && held == nil ? 0 : max(minimum, locked)
        let liquid = account?["status"]?[0]?.stringValue == "Liquid" && details["status"]?[0]?.stringValue == "Live"
        let reducible = liquid && amount > floor ? min(supply, amount - floor) : 0
        return Funds(
            free: amount,
            total: amount + onHold,
            transferable: reducible,
            minimum: minimum,
            exists: account != nil
        )
    }
}

extension NetworkServices: BalanceServicing {
    static func quantity(_ value: Any) throws -> BigUInt {
        guard let string = value as? String, string.hasPrefix("0x"), string.count <= 66,
              let quantity = BigUInt(string.dropFirst(2), radix: 16)
        else { throw WalletError.network("Invalid EVM quantity.") }
        return quantity
    }

    static func amount(_ value: BigUInt, decimals: Int) throws -> TokenAmount {
        guard let amount = TokenAmount(units: String(value), decimals: decimals)
        else { throw WalletError.unsupportedAsset }
        return amount
    }

    /// A finalized block and the runtime verified at it, shared by every
    /// asset of one network in a balance refresh.
    struct BlockContext {
        let block: String
        let runtime: SubstrateRuntime
    }

    func blockContext(_ id: ChainID) async throws -> BlockContext {
        let block = try await blockHash(id)
        return try await BlockContext(block: block, runtime: runtime(id, block: block))
    }

    /// The current head of an EVM network as a block number, for every
    /// balance read of one refresh or preparation, so ETH and token balances
    /// come from one block. ("finalized" lags about 13 minutes on Ethereum.)
    func evmHead(_ id: ChainID) async throws -> String {
        try await "0x" + String(Self.quantity(rpc(id, "eth_blockNumber")), radix: 16)
    }

    /// `fixedBlock` is a Substrate block hash or an EVM block number; without
    /// it a Substrate read takes the finalized head and an EVM read "latest".
    func funds(
        _ asset: AssetID,
        address: String,
        at fixedBlock: String? = nil,
        context: BlockContext? = nil
    ) async throws -> Funds {
        let chain = try Catalog.chain(asset.chainID)
        let soraToken = chain.id == .soraMainnet ? await catalogRegistry().byWalletID[asset] : nil
        guard chain.id == .soraMainnet ? soraToken != nil : [.solana, .ton].contains(chain.ecosystem) || chain.assets.contains(where: { $0.key == asset.key }) else {
            throw WalletError.unsupportedAsset
        }
        if let network = chain.ton {
            guard let master = TonJetton.master(asset) else {
                guard asset.isNative else { throw WalletError.unsupportedAsset }
                return try await tonNode(network).funds(address)
            }
            return try await tonNode(network).jettonFunds(address, master: master)
        }
        if let deployment = chain.iroha {
            return try await IrohaLedger(deployment: deployment, session: session).funds(address: address)
        }
        if chain.ecosystem == .solana {
            if !asset.isNative { return try await solanaTokenFunds(asset, owner: address) }
            let account = try await solanaAccount(address, on: chain.id)
            let total = BigUInt(account?.lamports ?? 0)
            return Funds(free: total, total: total, transferable: account?.canTransferSOL == true ? total : 0,
                         minimum: 0, exists: account != nil)
        }
        if let prefix = chain.prefix {
            let block: String
            let rt: SubstrateRuntime
            if let context {
                block = context.block
                rt = context.runtime
            } else {
                if let fixedBlock {
                    block = fixedBlock
                } else {
                    block = try await blockHash(chain.id)
                }
                rt = try await runtime(chain.id, block: block)
            }
            let key = try SS58AddressFactory().accountId(fromAddress: address, type: prefix)
            if asset.isNative {
                return try await Funds.system(
                    value(rt, chain.id, block: block, module: "System", name: "Account", keys: [key]),
                    minimum: rt.existentialDeposit
                )
            }
            if let token = soraToken {
                let record = try await value(rt, chain.id, block: block, module: "Tokens", name: "Accounts",
                                             keys: [key, token.currencyID])
                return try Funds.soraToken(record)
            }
            guard var index = UInt32(asset.key.dropFirst(6))?.littleEndian else { throw WalletError.unsupportedAsset }
            let encoded = withUnsafeBytes(of: &index) { Data($0) }
            let keys = [encoded, key]
            async let details = value(rt, chain.id, block: block, module: "Assets", name: "Asset", keys: [encoded])
            async let holder = value(rt, chain.id, block: block, module: "Assets", name: "Account", keys: keys)
            async let frozen = value(
                rt,
                chain.id,
                block: block,
                module: "AssetsFreezer",
                name: "FrozenBalances",
                keys: keys
            )
            async let held = value(
                rt,
                chain.id,
                block: block,
                module: "AssetsHolder",
                name: "BalancesOnHold",
                keys: keys
            )
            guard let record = try await details else { throw WalletError.unsupportedAsset }
            return try await Funds.asset(holder, details: record, frozen: frozen, held: held)
        }
        let result: Any
        let block = fixedBlock ?? "latest"
        if asset.isNative {
            result = try await rpc(chain.id, "eth_getBalance", [address, block])
        } else {
            let input = "0x70a08231" + String(repeating: "0", count: 24) + address.dropFirst(2)
            result = try await rpc(
                chain.id,
                "eth_call",
                [["to": String(asset.key.dropFirst(6)), "data": input], block]
            )
            guard (result as? String)?.count == 66 else { throw WalletError.network("Invalid ERC-20 balance.") }
        }
        let amount = try Self.quantity(result)
        return Funds(free: amount, total: amount, transferable: amount, minimum: 0, exists: amount > 0)
    }

    static func boundedFunds(
        timeout: Duration = .seconds(15),
        read: @escaping @Sendable () async throws -> Funds
    ) async throws -> Funds {
        // A cancelled waiter on shared runtime metadata can remain suspended until the
        // underlying decode completes. Deliver the timeout without joining that waiter.
        let (results, continuation) = AsyncThrowingStream<Funds, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let worker = Task {
            do {
                try continuation.yield(await read())
                continuation.finish()
            } catch { continuation.finish(throwing: error) }
        }
        let timer = Task {
            try await Task.sleep(for: timeout)
            continuation.finish(throwing: WalletError.network("Balance request timed out."))
        }
        defer {
            worker.cancel()
            timer.cancel()
            continuation.finish()
        }
        var iterator = results.makeAsyncIterator()
        guard let funds = try await iterator.next() else { throw CancellationError() }
        return funds
    }

    func balances(of walletID: WalletID, assets: [AssetID]) async -> [AssetID: Result<AssetBalance, WalletError>] {
        let ids = Set(assets)
        // The assets of one Substrate network read one finalized block, so the head,
        // the runtime version and the code hash are fetched once for all of them.
        // Those of one EVM network read one head block, so ETH and its tokens agree.
        var contexts: [ChainID: Task<BlockContext, Error>] = [:]
        var heads: [ChainID: Task<String, Error>] = [:]
        for (chainID, members) in Dictionary(grouping: ids, by: \.chainID) where members.count > 1 {
            guard let chain = try? Catalog.chain(chainID) else { continue }
            if chain.prefix != nil {
                contexts[chainID] = Task { try await self.blockContext(chainID) }
            } else if chain.evmID != nil {
                heads[chainID] = Task { try await self.evmHead(chainID) }
            }
        }
        defer {
            for context in contexts.values {
                context.cancel()
            }
            for head in heads.values {
                head.cancel()
            }
        }
        let soraIDs = ids.filter { $0.chainID == .soraMainnet && !$0.isNative }
        let batched = soraIDs.count > 4 ? soraIDs : []
        let soraRegistry = ids.contains { $0.chainID == .soraMainnet } ? await catalogRegistry() : nil
        let soraContext = contexts[.soraMainnet]
        async let soraBalances = accountTokenBalances(batched, wallet: walletID, registry: soraRegistry, context: soraContext)
        var results = await withTaskGroup(of: (AssetID, Result<AssetBalance, WalletError>).self) { group in
            for id in ids.subtracting(batched) {
                let context = contexts[id.chainID]
                let head = heads[id.chainID]
                group.addTask {
                    do {
                        if id.chainID == Catalog.bitcoinID {
                            guard id == BitcoinNetworkService.assetID else { throw WalletError.unsupportedAsset }
                            let descriptor = try await self.store.bitcoinDiscovery(of: walletID)
                            let reserved = try await self.store.reservedBitcoinInputs()
                            let balance = try await self.bitcoin.balance(descriptor, excluding: reserved)
                            guard try await self.store.bitcoinDiscovery(of: walletID) == descriptor else {
                                throw WalletError.walletNotFound
                            }
                            return (id, .success(balance))
                        }
                        let chain = try Catalog.chain(id.chainID)
                        guard let decimals = chain.id == .soraMainnet ? soraRegistry?.byWalletID[id]?.decimals : chain.assets.first(where: { $0.key == id.key })?.decimals
                        else { throw WalletError.unsupportedAsset }
                        // TonAPI can refuse for several seconds before it answers.
                        let funds = try await Self.boundedFunds(timeout: .seconds(chain.ton == nil ? 15 : 30)) {
                            let address = try await self.store.address(of: walletID, on: id.chainID)
                            try Task.checkCancellation()
                            return try await self.funds(id, address: address, at: head?.value, context: context?.value)
                        }
                        return try (id, .success(AssetBalance(
                            assetID: id,
                            total: Self.amount(funds.total, decimals: decimals),
                            transferable: Self.amount(funds.transferable, decimals: decimals),
                            locked: Self.amount(funds.total - funds.transferable, decimals: decimals)
                        )))
                    } catch { return (id, .failure(error as? WalletError ?? .network("Could not decode the balance.")))
                    }
                }
            }
            var results: [AssetID: Result<AssetBalance, WalletError>] = [:]
            for await(id, result) in group {
                results[id] = result
            }
            return results
        }
        results.merge(await soraBalances) { existing, _ in existing }
        return results
    }
}
