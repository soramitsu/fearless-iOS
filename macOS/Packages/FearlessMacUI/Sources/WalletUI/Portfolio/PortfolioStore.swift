import Foundation
import Observation
import WalletCore

/// How one network's balances fared in the current sync.
enum ChainSyncState: Equatable {
    case syncing
    case synced
    case failed(String)
}

/// Balances and prices of the selected wallet. Each network is fetched on
/// its own, so a network that fails never hides or delays the others.
@MainActor
@Observable
final class PortfolioStore {
    @ObservationIgnored private let services: WalletServices

    private(set) var chains: [Chain] = []
    /// The tokens every wallet lists, whether it holds them or not.
    private(set) var catalogAssets: [Asset] = []
    /// Other tokens the selected wallet holds, by network.
    private(set) var heldAssets: [ChainID: [Asset]] = [:]
    private(set) var catalogLoaded = false
    private(set) var balances: [AssetID: BalanceState] = [:]
    private(set) var prices: [String: AssetPrice] = [:]
    private(set) var priceError: String?
    private(set) var chainSync: [ChainID: ChainSyncState] = [:]
    private(set) var isRefreshing = false
    private(set) var lastUpdated: Date?
    private(set) var walletID: WalletID?
    private(set) var priceCurrency: FiatCurrency?
    @ObservationIgnored private var generation = 0

    init(services: WalletServices) {
        self.services = services
    }

    /// Drops everything that belongs to a wallet (on lock and on wallet switch).
    func reset() {
        generation += 1
        balances = [:]
        heldAssets = [:]
        prices = [:]
        priceError = nil
        chainSync = [:]
        isRefreshing = false
        lastUpdated = nil
        walletID = nil
        priceCurrency = nil
    }

    func loadCatalogIfNeeded() async {
        guard !catalogLoaded else { return }
        await loadCatalog()
    }

    private func loadCatalog() async {
        let current = generation
        let catalog = services.catalog
        async let chainList = catalog.chains()
        async let assetList = listedWalletAssets()
        let (loadedChains, loadedAssets) = await (chainList, assetList)
        guard current == generation else { return }
        chains = loadedChains.sorted { $0.sortOrder == $1.sortOrder ? $0.name < $1.name : $0.sortOrder < $1.sortOrder }
        if catalogAssets != loadedAssets {
            let decimals = Dictionary((loadedAssets + heldAssets.values.flatMap { $0 }).map { ($0.id, $0.decimals) }, uniquingKeysWith: { first, _ in first })
            balances = balances.filter { id, state in
                guard let precision = decimals[id] else { return false }
                return state.balance.map { $0.total.decimals == precision } ?? true
            }
            catalogAssets = loadedAssets
        }
        catalogLoaded = true
    }

    private func listedWalletAssets() async -> [Asset] {
        async let catalog = services.catalog.assets()
        let listed = await services.polkaswap?.cachedAssets() ?? PolkaswapAsset.builtIns
        let precisionByID = Dictionary(listed.map { ($0.assetID, $0.decimals) }, uniquingKeysWith: { first, _ in first })
        return await catalog.filter { $0.chainID != .soraMainnet || precisionByID[$0.id] == $0.decimals }
    }

    /// The catalog and the other tokens the selected wallet holds.
    var assets: [Asset] {
        guard !heldAssets.isEmpty else { return catalogAssets }
        let listed = Set(catalogAssets.map(\.id))
        return catalogAssets + chains.flatMap { heldAssets[$0.id] ?? [] }.filter { !listed.contains($0.id) }
    }

    func chain(_ id: ChainID) -> Chain? {
        chains.first { $0.id == id }
    }

    func asset(_ id: AssetID) -> Asset? {
        assets.first { $0.id == id }
    }

    func price(of id: AssetID) -> AssetPrice? {
        asset(id)?.priceID.flatMap { prices[$0] }
    }

    /// Chains the wallet has an account for.
    func chains(for wallet: Wallet, includeTestnets: Bool) -> [Chain] {
        chains.filter { wallet.ecosystems.contains($0.ecosystem) && (includeTestnets || !$0.isTestnet) }
    }

    /// Fetches balances network by network and prices alongside. Values
    /// already on screen stay until their replacement arrives.
    func refreshIfCatalogChanged(wallet: Wallet, fiat: FiatCurrency, includeTestnets: Bool) async {
        let current = generation
        let latest = await listedWalletAssets()
        guard current == generation, self.walletID == wallet.id, latest != catalogAssets else { return }
        await refresh(wallet: wallet, fiat: fiat, includeTestnets: includeTestnets, discoverSora: false)
    }

    func refresh(wallet: Wallet, fiat: FiatCurrency, includeTestnets: Bool, discoverSora: Bool = true) async {
        generation += 1
        let current = generation
        if walletID != wallet.id {
            balances = [:]
            heldAssets = [:]
            chainSync = [:]
            lastUpdated = nil
            walletID = wallet.id
        }
        if priceCurrency != fiat {
            prices = [:]
            priceCurrency = fiat
        }
        isRefreshing = true
        await loadCatalog()
        guard current == generation else { return }

        // Refresh the Polkaswap whitelist alongside balances from the cached catalog.
        if discoverSora, wallet.account(for: .substrate) != nil, let service = services.polkaswap {
            Task { [weak self] in
                guard (try? await service.assets()) != nil, let self, current == self.generation else { return }
                await self.refreshIfCatalogChanged(wallet: wallet, fiat: fiat, includeTestnets: includeTestnets)
            }
        }

        let wanted = chains(for: wallet, includeTestnets: includeTestnets)
        let wantedIDs = Set(wanted.map(\.id))
        chainSync = chainSync.filter { wantedIDs.contains($0.key) }
        // The account says which tokens it holds. The network's own coin is asked
        // for separately, so a failing token list never hides it.
        let heldService = services.heldTokens
        let heldChains = (heldService?.heldTokenChains ?? []).intersection(wantedIDs)
        var assetsByChain: [ChainID: [AssetID]] = [:]
        for asset in assets where wantedIDs.contains(asset.chainID) {
            if !heldChains.contains(asset.chainID) || asset.id.isNative { assetsByChain[asset.chainID, default: []].append(asset.id) }
            if balances[asset.id]?.balance == nil { balances[asset.id] = .loading }
        }
        for chain in wanted { chainSync[chain.id] = .syncing }

        let priceIDs = Set(assets.filter { wantedIDs.contains($0.chainID) }.compactMap(\.priceID))
        let priceTask = Task { await self.fetchPrices(priceIDs, in: fiat) }

        let balanceService = services.balances
        let walletID = wallet.id
        var waiting: [ChainID: Int] = [:]
        for chainID in assetsByChain.keys { waiting[chainID, default: 0] += 1 }
        for chainID in heldChains { waiting[chainID, default: 0] += 1 }
        await withTaskGroup(of: Answer.self) { group in
            for (chainID, assetIDs) in assetsByChain {
                group.addTask {
                    .balances(chainID, await balanceService.balances(of: walletID, assets: assetIDs))
                }
            }
            if let heldService {
                for chainID in heldChains {
                    group.addTask {
                        .tokens(chainID, await heldService.heldTokens(of: walletID, on: chainID))
                    }
                }
            }
            for await answer in group {
                guard current == generation else { continue }
                let chainID: ChainID
                let failure: String?
                switch answer {
                case let .balances(id, results): (chainID, failure) = (id, apply(results, requested: assetsByChain[id] ?? []))
                case let .tokens(id, tokens): (chainID, failure) = (id, apply(tokens, on: id))
                }
                waiting[chainID, default: 1] -= 1
                if let failure {
                    if case .failed? = chainSync[chainID] {} else { chainSync[chainID] = .failed(failure) }
                } else if waiting[chainID] == 0, chainSync[chainID] == .syncing {
                    chainSync[chainID] = .synced
                }
            }
        }
        // A network with no assets in the catalog has nothing to wait for.
        if current == generation {
            for chain in wanted where waiting[chain.id] == nil { chainSync[chain.id] = .synced }
        }

        let priceResult = await priceTask.value
        guard current == generation else { return }
        switch priceResult {
        case .success(let fetched):
            prices = fetched
            priceError = nil
        case .failure(let error):
            priceError = ErrorText.message(for: error)
        }
        // Tokens found in this refresh were not known when the prices were asked for.
        let found = Set(assets.filter { wantedIDs.contains($0.chainID) }.compactMap(\.priceID)).subtracting(priceIDs)
        if !found.isEmpty, priceError == nil {
            let more = await fetchPrices(found, in: fiat)
            guard current == generation else { return }
            switch more {
            case .success(let fetched): prices.merge(fetched) { _, new in new }
            case .failure(let error): priceError = ErrorText.message(for: error)
            }
        }
        isRefreshing = false
        lastUpdated = Date()
    }

    private enum Answer: Sendable {
        case balances(ChainID, [AssetID: Result<AssetBalance, WalletError>])
        case tokens(ChainID, HeldTokens)
    }

    private func fetchPrices(_ ids: Set<String>, in fiat: FiatCurrency) async -> Result<[String: AssetPrice], Error> {
        guard !ids.isEmpty else { return .success([:]) }
        do {
            return .success(try await services.prices.prices(for: ids, in: fiat))
        } catch {
            return .failure(error)
        }
    }

    /// Keeps the last known balance on screen and says that it is one.
    private func fail(_ assetID: AssetID, _ message: String) {
        guard var balance = balances[assetID]?.balance else {
            balances[assetID] = .failed(message)
            return
        }
        balance.isCurrent = false
        balances[assetID] = .loaded(balance)
    }

    /// Shows what the account holds. A token that could not be read keeps its last
    /// amount or says so: it never turns into a zero.
    private func apply(_ tokens: HeldTokens, on chainID: ChainID) -> String? {
        var failure = tokens.problem.map { ErrorText.message(for: $0) }
        let listed = Set(catalogAssets.map(\.id)), old = heldAssets[chainID] ?? []
        var held = tokens.assets.filter { $0.chainID == chainID && !$0.id.isNative && !listed.contains($0.id) }
        if failure != nil {
            let named = Set(held.map(\.id))
            held += old.filter { !named.contains($0.id) }
        }
        heldAssets[chainID] = held.isEmpty ? nil : held
        let shown = Set(held.map(\.id))
        for asset in old where !shown.contains(asset.id) { balances[asset.id] = nil }
        for asset in assets where asset.chainID == chainID && !asset.id.isNative {
            if let balance = tokens.balances[asset.id] {
                balances[asset.id] = .loaded(balance)
            } else {
                let message = failure ?? "No answer for this asset."
                failure = message
                fail(asset.id, message)
            }
        }
        return failure
    }

    private func apply(_ results: [AssetID: Result<AssetBalance, WalletError>], requested: [AssetID]) -> String? {
        var failure: String?
        for assetID in requested {
            switch results[assetID] {
            case .success(let balance)?:
                balances[assetID] = .loaded(balance)
            case .failure(let error)?:
                let message = ErrorText.message(for: error)
                failure = failure ?? message
                fail(assetID, message)
            case nil:
                let message = "No answer for this asset."
                failure = failure ?? message
                fail(assetID, message)
            }
        }
        return failure
    }

    // MARK: Derived

    /// Every asset of the networks the wallet can use, in catalog order.
    func rows(for wallet: Wallet?) -> [AssetRow] {
        guard let wallet else { return [] }
        let chainByID = Dictionary(chains.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let walletBalances = walletID == wallet.id ? balances : [:]
        let ecosystems = wallet.ecosystems
        return assets.compactMap { asset in
            guard let chain = chainByID[asset.chainID], ecosystems.contains(chain.ecosystem) else { return nil }
            return AssetRow(
                asset: asset,
                chain: chain,
                balance: walletBalances[asset.id] ?? .loading,
                price: asset.priceID.flatMap { prices[$0] }
            )
        }
        .sorted { lhs, rhs in
            lhs.chain.sortOrder == rhs.chain.sortOrder ? lhs.asset.id.isNative && !rhs.asset.id.isNative : lhs.chain.sortOrder < rhs.chain.sortOrder
        }
    }

    /// Networks asked in this sync, with how many answered and how many gave up.
    var syncCounts: (done: Int, failed: Int, total: Int) {
        var done = 0
        var failed = 0
        for state in chainSync.values {
            switch state {
            case .synced: done += 1
            case .failed: failed += 1
            case .syncing: break
            }
        }
        return (done, failed, chainSync.count)
    }

    var failedChains: [(chain: Chain, message: String)] {
        chains.compactMap { chain in
            if case .failed(let message)? = chainSync[chain.id] { return (chain, message) }
            return nil
        }
    }
}
