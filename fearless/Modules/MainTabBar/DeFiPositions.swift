import BigInt
import Foundation
import SoraFoundation
import SSFModels
import SSFPools

enum DeFiHubPositionRowKind: Equatable {
    case position
    case status
    case empty
    case loading
}

enum DeFiPositionFreshness: Equatable {
    case current
    case stale
    case unavailable
}

struct DeFiHubPositionRow: Equatable {
    let id: String
    let feature: DeFiFeature?
    let kind: DeFiHubPositionRowKind
    let title: String
    let subtitle: String
    let assetKeys: [AssetKey]
    let freshness: DeFiPositionFreshness
    /// Set on pool positions, which have their own cell and open that pool.
    let liquidity: DeFiLiquidityPosition?
    /// Set on Polkamarkt positions, which open that market.
    let marketId: String?

    init(
        id: String,
        feature: DeFiFeature?,
        kind: DeFiHubPositionRowKind,
        title: String,
        subtitle: String,
        assetKeys: [AssetKey] = [],
        freshness: DeFiPositionFreshness = .current,
        liquidity: DeFiLiquidityPosition? = nil,
        marketId: String? = nil
    ) {
        self.id = id
        self.feature = feature
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.assetKeys = assetKeys
        self.freshness = freshness
        self.liquidity = liquidity
        self.marketId = marketId
    }

    static var loadingPositions: DeFiHubPositionRow {
        loading(NSLocalizedString("ux.positions_loading", value: "Checking your holdings and rewards.", comment: ""))
    }

    static func loading(_ subtitle: String) -> DeFiHubPositionRow {
        DeFiHubPositionRow(
            id: "positions:loading",
            feature: nil,
            kind: .loading,
            title: NSLocalizedString("earn.positions.loading", value: "Loading positions…", comment: ""),
            subtitle: subtitle
        )
    }

    fileprivate var isDust: Bool { liquidity?.isDust == true }
}

protocol DeFiPositionSourceLoading {
    var feature: DeFiFeature { get }
    var title: String { get }

    func loadPositions() async throws -> [DeFiHubPositionRow]
}

extension DeFiPositionSourceLoading {
    var sourceId: String { "\(feature):\(title)" }
}

struct DeFiPositionsSnapshot: Equatable {
    let rows: [DeFiHubPositionRow]
    let hasPositivePositions: Bool
    let hasPartialFailure: Bool
    /// What was not checked although nothing failed, such as a network this wallet has no account on.
    var note: String?

    /// Several failures say the same thing, so they share one row that names them and retries them all.
    var displayRows: [DeFiHubPositionRow] {
        let failed = rows.filter { $0.kind == .status && $0.freshness == .unavailable }
        guard failed.count > 1 else { return rows }
        return rows.filter { !failed.contains($0) } + [
            DeFiHubPositionRow(
                id: "status:unavailable",
                feature: nil,
                kind: .status,
                title: NSLocalizedString(
                    "earn.positions.some_unavailable",
                    value: "Some positions could not be loaded",
                    comment: ""
                ),
                subtitle: String(
                    format: NSLocalizedString(
                        "earn.positions.tap_to_retry",
                        value: "%@. Tap to try again.",
                        comment: "Names of the features that failed to load"
                    ),
                    Self.names(of: failed.compactMap(\.feature))
                ),
                freshness: .unavailable
            )
        ]
    }

    static func names(of features: [DeFiFeature]) -> String {
        let formatter = ListFormatter()
        // The joining word has to be in the language of the names and of the sentence around them.
        formatter.locale = Bundle.main.preferredLocalizations.first.map(Locale.init(identifier:)) ?? .current
        let titles = DeFiFeature.allCases.filter(features.contains).map(\.title)
        return formatter.string(from: titles) ?? titles.joined(separator: ", ")
    }
}

struct DeFiPositionProviders {
    var sources: [DeFiPositionSourceLoading] = []
    var explicitlyUnavailableRows: [DeFiHubPositionRow] = []
    var note: String?
}

final class DeFiPositionsAggregator {
    private enum Outcome {
        case pending
        case loaded([DeFiHubPositionRow])
        case failed
    }

    private let makeProviders: () -> DeFiPositionProviders
    private let sourceTimeout: TimeInterval
    private var lastKnownBySource: [String: [DeFiHubPositionRow]] = [:]
    private let cacheLock = NSLock()
    private var latestRequestId = UUID()

    /// `makeProviders` runs on every load, so a network that connected since the last one is included.
    init(sourceTimeout: TimeInterval = 30, makeProviders: @escaping () -> DeFiPositionProviders) {
        self.sourceTimeout = sourceTimeout
        self.makeProviders = makeProviders
    }

    convenience init(
        sources: [DeFiPositionSourceLoading],
        explicitlyUnavailableRows: [DeFiHubPositionRow]
    ) {
        let providers = DeFiPositionProviders(
            sources: sources,
            explicitlyUnavailableRows: explicitlyUnavailableRows
        )
        self.init { providers }
    }

    private func beginRequest() -> UUID? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard !Task.isCancelled else { return nil }
        let requestId = UUID()
        latestRequestId = requestId
        return requestId
    }

    private func cache(_ positions: [DeFiHubPositionRow], sourceId: String, requestId: UUID) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard latestRequestId == requestId, !Task.isCancelled else { return }
        lastKnownBySource[sourceId] = positions
    }

    private func cachedPositions(sourceId: String) -> [DeFiHubPositionRow] {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return lastKnownBySource[sourceId] ?? []
    }

    /// Loads every source at once. `onUpdate` receives what is known so far whenever a source answers, so one slow
    /// network never hides the positions on the others.
    func load(onUpdate: ((DeFiPositionsSnapshot) async -> Void)? = nil) async -> DeFiPositionsSnapshot {
        guard let requestId = beginRequest() else {
            return DeFiPositionsSnapshot(rows: [], hasPositivePositions: false, hasPartialFailure: false)
        }
        let providers = makeProviders()
        var outcomes = [Outcome](repeating: .pending, count: providers.sources.count)
        if providers.sources.isNotEmpty {
            await onUpdate?(snapshot(of: providers, outcomes: outcomes))
        }

        await withTaskGroup(of: (Int, Outcome).self) { group in
            for (index, source) in providers.sources.enumerated() {
                group.addTask { [sourceTimeout] in
                    (index, await Self.outcome(of: source, timeout: sourceTimeout))
                }
            }
            for await(index, outcome) in group {
                guard !Task.isCancelled else { continue }
                outcomes[index] = outcome
                if case let .loaded(rows) = outcome {
                    cache(
                        rows.filter { $0.kind == .position },
                        sourceId: providers.sources[index].sourceId,
                        requestId: requestId
                    )
                }
                let isLast = !outcomes.contains { if case .pending = $0 { return true } else { return false } }
                if !isLast {
                    await onUpdate?(snapshot(of: providers, outcomes: outcomes))
                }
            }
        }
        return snapshot(of: providers, outcomes: outcomes)
    }

    /// A node that never answers must end as a failure the user can retry, not as endless loading. The read itself may
    /// ignore cancellation, so this returns at the limit without waiting for it.
    private static func outcome(of source: DeFiPositionSourceLoading, timeout: TimeInterval) async -> Outcome {
        let result = AsyncStream<Outcome> { continuation in
            let read = Task {
                let rows = try? await source.loadPositions()
                continuation.yield(rows.map(Outcome.loaded) ?? .failed)
                continuation.finish()
            }
            let limit = Task {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                continuation.finish()
            }
            continuation.onTermination = { _ in
                read.cancel()
                limit.cancel()
            }
        }
        for await outcome in result {
            return outcome
        }
        return .failed
    }

    private func snapshot(of providers: DeFiPositionProviders, outcomes: [Outcome]) -> DeFiPositionsSnapshot {
        var positions: [DeFiHubPositionRow] = []
        var statuses = providers.explicitlyUnavailableRows
        var pending: [DeFiFeature] = []

        for (source, outcome) in zip(providers.sources, outcomes) {
            switch outcome {
            case .pending:
                positions.append(contentsOf: cachedPositions(sourceId: source.sourceId))
                pending.append(source.feature)
            case let .loaded(rows):
                positions.append(contentsOf: rows.filter { $0.kind == .position })
                statuses.append(contentsOf: rows.filter { $0.kind == .status })
            case .failed:
                let cached = cachedPositions(sourceId: source.sourceId)
                positions.append(contentsOf: cached)
                statuses.append(failureRow(for: source, hasCachedPositions: cached.isNotEmpty))
            }
        }

        let hasFailure = statuses.isNotEmpty
        let hasPositions = positions.isNotEmpty
        // Positions of one kind stay together, and within a kind the ones too small to matter come last.
        positions.sort { Self.order($0) < Self.order($1) }
        statuses.sort { ($0.title, $0.id) < ($1.title, $1.id) }
        if pending.isNotEmpty {
            let nothingKnownYet = !hasPositions && pending.count == outcomes.count
            statuses.append(
                nothingKnownYet ? .loadingPositions : .loading(DeFiPositionsSnapshot.names(of: pending))
            )
        } else if !hasPositions, !hasFailure {
            positions.append(
                DeFiHubPositionRow(
                    id: "positions:empty",
                    feature: nil,
                    kind: .empty,
                    title: NSLocalizedString("ux.positions_empty", value: "You have no active positions", comment: ""),
                    subtitle: NSLocalizedString("ux.positions_explore", value: "Explore ways to earn below.", comment: "")
                )
            )
        }

        return DeFiPositionsSnapshot(
            rows: positions + statuses,
            hasPositivePositions: hasPositions,
            hasPartialFailure: hasFailure,
            note: providers.note
        )
    }

    /// By kind, then with leftovers last, then by name.
    private static func order(_ row: DeFiHubPositionRow) -> (Int, String) {
        let kinds = DeFiFeature.allCases
        let kind = row.feature.flatMap(kinds.firstIndex(of:)) ?? kinds.endIndex
        return (kind * 2 + (row.isDust ? 1 : 0), "\(row.title)\0\(row.id)")
    }

    private func failureRow(for source: DeFiPositionSourceLoading, hasCachedPositions: Bool) -> DeFiHubPositionRow {
        let title = hasCachedPositions
            ? NSLocalizedString("earn.positions.stale_title", value: "%@ positions are stale", comment: "")
            : NSLocalizedString("earn.positions.unavailable_title", value: "%@ positions unavailable", comment: "")
        return DeFiHubPositionRow(
            id: "status:\(source.feature):\(hasCachedPositions ? "stale" : "unavailable")",
            feature: source.feature,
            kind: .status,
            title: String(format: title, source.title),
            subtitle: hasCachedPositions
                ? NSLocalizedString("ux.positions_stale", value: "Showing your last loaded positions. Try again to update them.", comment: "")
                : NSLocalizedString("ux.positions_unavailable", value: "These positions could not be loaded. Try again.", comment: ""),
            freshness: hasCachedPositions ? .stale : .unavailable
        )
    }
}

enum DeFiPositionRowFactory {
    static func liquidityPools(
        _ positions: [AccountPool],
        chain: ChainModel
    ) throws -> [DeFiHubPositionRow] {
        try positions.compactMap { position in
            guard position.chainId.caseInsensitiveCompare(chain.chainId) == .orderedSame else {
                throw SoraLiquidityPoolPositionError.identityMismatch(poolId: position.poolId)
            }

            let baseAsset = try exactAsset(position.baseAssetId, chain: chain)
            let targetAsset = try exactAsset(position.targetAssetId, chain: chain)
            guard baseAsset.assetKey != targetAsset.assetKey else {
                throw SoraLiquidityPoolPositionError.identityMismatch(poolId: position.poolId)
            }
            guard let baseBalance = position.baseAssetPooled,
                  let targetBalance = position.targetAssetPooled,
                  let share = position.accountPoolShare,
                  baseBalance >= .zero,
                  targetBalance >= .zero,
                  share >= .zero else {
                throw SoraLiquidityPoolPositionError.balanceUnavailable(poolId: position.poolId)
            }
            guard baseBalance > .zero || targetBalance > .zero || share > .zero else {
                return nil
            }

            let baseKey = baseAsset.assetKey
            let targetKey = targetAsset.assetKey
            let liquidity = DeFiLiquidityPosition(
                pool: position,
                baseAsset: baseAsset,
                targetAsset: targetAsset,
                baseAmount: baseBalance,
                targetAmount: targetBalance,
                sharePercent: share
            )

            return DeFiHubPositionRow(
                id: [
                    "liquidity-pool",
                    canonicalComponent(baseKey),
                    canonicalComponent(targetKey),
                    lengthPrefixed(position.poolId),
                    lengthPrefixed(position.accountId)
                ].joined(separator: "|"),
                feature: .liquidityPools,
                kind: .position,
                title: DeFiLiquidityPositionViewModel.pairTitle(liquidity),
                subtitle: DeFiLiquidityPositionViewModel.amounts(of: liquidity, locale: locale),
                assetKeys: [baseKey, targetKey],
                liquidity: liquidity
            )
        }
    }

    static func demeter(
        _ positions: [DemeterAccountPosition],
        chain: ChainModel
    ) -> [DeFiHubPositionRow] {
        positions.filter(\.isActive).map { position in
            let poolSymbol = DemeterFormatting.symbol(for: position.identity.poolAssetId, in: chain)
            let rewardSymbol = DemeterFormatting.symbol(for: position.identity.rewardAssetId, in: chain)
            let title = position.identity.isFarm
                ? NSLocalizedString("earn.farm_title", value: "Farm %@", comment: "Token deposited in a farm")
                : NSLocalizedString("earn.stake_title", value: "Stake %@", comment: "Token staked in Demeter")
            let deposited = DemeterFormatting.natural(
                position.pooledTokens, assetId: position.identity.poolAssetId, chain: chain
            ).map { DeFiAmountFormatting.amount($0, locale: locale) } ?? position.pooledTokens
            let rewards = DemeterFormatting.natural(
                position.rewards, assetId: position.identity.rewardAssetId, chain: chain
            ).map { DeFiAmountFormatting.amount($0, locale: locale) } ?? position.rewards
            return DeFiHubPositionRow(
                id: [
                    "demeter",
                    position.identity.baseAssetId,
                    position.identity.poolAssetId,
                    position.identity.rewardAssetId,
                    String(position.identity.isFarm)
                ].joined(separator: ":"),
                feature: .farming,
                kind: .position,
                title: String(format: title, poolSymbol),
                subtitle: String(
                    format: NSLocalizedString(
                        "earn.farm_summary",
                        value: "Deposited %@ · Rewards %@",
                        comment: "Deposited amount, then reward amount with its token"
                    ),
                    deposited, "\(rewards) \(rewardSymbol)"
                )
            )
        }
    }

    static func polkamarkt(_ positions: [PolkamarktPosition]) -> [DeFiHubPositionRow] {
        positions.filter {
            (BigUInt($0.shares, radix: 10) ?? .zero) > .zero ||
                (BigUInt($0.netCollateralPaid, radix: 10) ?? .zero) > .zero
        }.map { position in
            let outcome = outcomeTitle(position.outcome)
            let shares = String(
                format: NSLocalizedString("earn.market.shares", value: "%@ shares", comment: "Shares in a market"),
                BigUInt(position.shares, radix: 10)
                    .flatMap { Decimal.fromSubstrateAmount($0, precision: Int16(PolkamarktConstants.precision)) }
                    .map { DeFiAmountFormatting.amount($0, locale: locale) } ?? position.shares
            )
            let marketName = String(
                format: NSLocalizedString("earn.market.title", value: "Market #%@", comment: ""),
                position.marketId
            )
            let status = marketStatusTitle(position.status)
            return DeFiHubPositionRow(
                id: "polkamarkt:\(position.id)",
                feature: .polkamarkt,
                kind: .position,
                title: position.question.map(shortQuestion) ?? "\(marketName) · \(outcome)",
                subtitle: (position.question == nil ? [shares, status] : [outcome, shares, status])
                    .joined(separator: " · "),
                marketId: position.marketId.isEmpty ? nil : position.marketId
            )
        }
    }

    /// Some markets put their whole rule book after the question. The market's own page shows it in full.
    private static func shortQuestion(_ question: String) -> String {
        guard let end = question.firstIndex(where: { $0 == "?" || $0 == "？" }) else { return question }
        return String(question[...end])
    }

    private static func outcomeTitle(_ outcome: String) -> String {
        switch outcome.lowercased() {
        case "yes": return NSLocalizedString("earn.market.yes", value: "YES", comment: "Market outcome")
        case "no": return NSLocalizedString("earn.market.no", value: "NO", comment: "Market outcome")
        default: return outcome.uppercased()
        }
    }

    private static func marketStatusTitle(_ status: String) -> String {
        switch status.lowercased() {
        case "open": return NSLocalizedString("earn.market.open", value: "Open", comment: "Market status")
        case "locked": return NSLocalizedString("earn.market.locked", value: "Locked", comment: "Market status")
        case "resolved": return NSLocalizedString("earn.market.resolved", value: "Resolved", comment: "Market status")
        case "cancelled": return NSLocalizedString("earn.market.cancelled", value: "Cancelled", comment: "Market status")
        default: return status
        }
    }

    static func staking(
        _ locks: StakingLocks,
        chainAsset: ChainAsset,
        feature: DeFiFeature
    ) -> [DeFiHubPositionRow] {
        guard locks.total > .zero else { return [] }

        let symbol = chainAsset.asset.symbolUppercased
        let values: [(String, Decimal)] = [
            (NSLocalizedString("earn.staked", value: "%@ staked", comment: "Amount and token"), locks.staked),
            (NSLocalizedString("earn.unstaking", value: "%@ unstaking", comment: "Amount and token"), locks.unstaking),
            (NSLocalizedString("earn.redeemable", value: "%@ redeemable", comment: "Amount and token"), locks.redeemable),
            (
                NSLocalizedString("earn.claimable", value: "%@ claimable", comment: "Amount and token"),
                locks.claimable ?? .zero
            )
        ]
        let summary = values.compactMap { format, value in
            value > .zero
                ? String(format: format, "\(DeFiAmountFormatting.amount(value, locale: locale)) \(symbol)")
                : nil
        }.joined(separator: " · ")
        let title = stakingTitle(chainName: chainAsset.chain.name, feature: feature)

        return [
            DeFiHubPositionRow(
                id: [
                    feature == .nominationPools ? "nomination-pool" : "staking",
                    chainAsset.assetKey.chainId,
                    chainAsset.assetKey.assetId
                ].joined(separator: ":"),
                feature: feature,
                kind: .position,
                title: title,
                subtitle: summary
            )
        ]
    }

    private static func exactAsset(_ assetId: String, chain: ChainModel) throws -> ChainAsset {
        let matches = chain.chainAssets.filter {
            $0.asset.canonicalAssetId.caseInsensitiveCompare(assetId) == .orderedSame
        }
        guard matches.count == 1, let match = matches.first else {
            throw SoraLiquidityPoolPositionError.assetUnavailable(assetId: assetId)
        }
        return match
    }

    private static func canonicalComponent(_ key: AssetKey) -> String {
        [key.ecosystem, key.chainId, key.assetId]
            .map(lengthPrefixed)
            .joined(separator: ":")
    }

    private static func lengthPrefixed(_ value: String) -> String {
        "\(value.utf8.count)#\(value)"
    }

    static func stakingTitle(chainName: String, feature: DeFiFeature) -> String {
        String(
            format: feature == .nominationPools
                ? NSLocalizedString("earn.nomination_pool_on", value: "%@ nomination pool", comment: "Network name")
                : NSLocalizedString("earn.staking_on", value: "%@ staking", comment: "Network name"),
            chainName
        )
    }

    private static var locale: Locale { LocalizationManager.shared.selectedLocale }
}

enum SoraLiquidityPoolPositionError: LocalizedError, Equatable {
    case snapshotUnavailable
    case assetUnavailable(assetId: String)
    case identityMismatch(poolId: String)
    case balanceUnavailable(poolId: String)

    var errorDescription: String? {
        switch self {
        case .snapshotUnavailable:
            return "SORA returned no authoritative liquidity-position snapshot."
        case let .assetUnavailable(assetId):
            return "The SORA registry cannot identify exactly one pool asset for \(assetId)."
        case let .identityMismatch(poolId):
            return "SORA returned an invalid canonical asset identity for pool \(poolId)."
        case let .balanceUnavailable(poolId):
            return "The authoritative pooled balances are unavailable for SORA pool \(poolId)."
        }
    }
}

protocol SoraLiquidityPoolPositionLoading {
    func loadPositions(accountId: Data) async throws -> [AccountPool]
}

struct NativeSoraLiquidityPoolPositionLoader: SoraLiquidityPoolPositionLoading {
    let service: PolkaswapLiquidityPoolService

    func loadPositions(accountId: Data) async throws -> [AccountPool] {
        let snapshots = try await service.subscribeUserPools(accountId: accountId)
        for await snapshot in snapshots {
            guard let positions = snapshot.value else {
                throw SoraLiquidityPoolPositionError.snapshotUnavailable
            }
            return positions
        }
        throw SoraLiquidityPoolPositionError.snapshotUnavailable
    }
}

struct SoraLiquidityPoolDeFiPositionSource: DeFiPositionSourceLoading {
    let feature: DeFiFeature = .liquidityPools
    var title: String { feature.title }
    let chain: ChainModel
    let accountId: Data
    let loader: SoraLiquidityPoolPositionLoading

    func loadPositions() async throws -> [DeFiHubPositionRow] {
        let positions = try await loader.loadPositions(accountId: accountId)
        return try DeFiPositionRowFactory.liquidityPools(positions, chain: chain)
    }
}

private enum DeFiPositionSourceError: LocalizedError {
    case accountUnavailable
    case runtimeUnavailable

    var errorDescription: String? {
        switch self {
        case .accountUnavailable:
            return "The wallet has no account for this network."
        case .runtimeUnavailable:
            return "The network runtime is unavailable."
        }
    }
}

/// Reads both kinds of stake: `feature` is `.staking` for the account's own stake or `.nominationPools` for its share
/// of a pool.
private struct StakingDeFiPositionSource: DeFiPositionSourceLoading {
    let feature: DeFiFeature
    let chainAsset: ChainAsset
    let wallet: MetaAccountModel
    var title: String {
        DeFiPositionRowFactory.stakingTitle(chainName: chainAsset.chain.name, feature: feature)
    }

    func loadPositions() async throws -> [DeFiHubPositionRow] {
        guard let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
            throw DeFiPositionSourceError.accountUnavailable
        }
        guard let reader = StakingPositionReader(chainAsset: chainAsset) else {
            throw DeFiPositionSourceError.runtimeUnavailable
        }
        let locks = feature == .nominationPools
            ? try await reader.nominationPoolPosition(for: accountId)
            : try await reader.stakingPosition(for: accountId)
        return DeFiPositionRowFactory.staking(locks, chainAsset: chainAsset, feature: feature)
    }
}

private struct DemeterDeFiPositionSource: DeFiPositionSourceLoading {
    let feature: DeFiFeature = .farming
    let title = "Demeter"
    let wallet: MetaAccountModel
    let chain: ChainModel

    func loadPositions() async throws -> [DeFiHubPositionRow] {
        guard let service = DemeterRuntimeService(wallet: wallet, chain: chain) else {
            throw DeFiPositionSourceError.runtimeUnavailable
        }
        let snapshot = try await service.snapshot()
        return DeFiPositionRowFactory.demeter(snapshot.positions, chain: service.chain)
    }
}

private struct PolkamarktDeFiPositionSource: DeFiPositionSourceLoading {
    let feature: DeFiFeature = .polkamarkt
    let title = "Polkamarkt"
    let service: PolkamarktLiveService

    func loadPositions() async throws -> [DeFiHubPositionRow] {
        try await DeFiPositionRowFactory.polkamarkt(service.loadPositions())
    }
}

enum DeFiPositionProvidersFactory {
    static func providers(
        for wallet: MetaAccountModel,
        on availableChains: [ChainModel] = ChainRegistryFacade.sharedRegistry.availableChains
    ) -> DeFiPositionProviders {
        let chains = availableChains.filter { wallet.fetch(for: $0.accountRequest()) != nil }
        var sources: [DeFiPositionSourceLoading] = chains.flatMap { chain in
            chain.chainAssets
                .filter { StakingPositionReader.readsStaking(of: $0.asset, on: chain) }
                .map { StakingDeFiPositionSource(feature: .staking, chainAsset: $0, wallet: wallet) }
        }
        sources += chains.filter(StakingPositionReader.readsNominationPools).compactMap { chain in
            chain.utilityChainAssets().first.map {
                StakingDeFiPositionSource(feature: .nominationPools, chainAsset: $0, wallet: wallet)
            }
        }
        if let sora = chains.first(where: { $0.chainId == PolkamarktConstants.soraChainId }),
           let accountId = wallet.fetch(for: sora.accountRequest())?.accountId {
            let pools = PolkaswapLiquidityPoolServiceAssembly.buildService(
                for: sora,
                chainRegistry: ChainRegistryFacade.sharedRegistry
            )
            sources.append(SoraLiquidityPoolDeFiPositionSource(
                chain: sora,
                accountId: accountId,
                loader: NativeSoraLiquidityPoolPositionLoader(service: pools)
            ))
            sources.append(DemeterDeFiPositionSource(wallet: wallet, chain: sora))
            sources.append(PolkamarktDeFiPositionSource(service: PolkamarktLiveService(wallet: wallet, chain: sora)))
        }

        let unchecked = DeFiFeature.allCases.filter { feature in !sources.contains { $0.feature == feature } }
        guard unchecked.isNotEmpty else { return DeFiPositionProviders(sources: sources) }
        let note = String(
            format: NSLocalizedString(
                "earn.positions.not_checked",
                value: "Not checked: %@. This wallet has no account there, or the network is not connected.",
                comment: "Names of features whose positions were not read"
            ),
            DeFiPositionsSnapshot.names(of: unchecked)
        )
        guard sources.isEmpty else { return DeFiPositionProviders(sources: sources, note: note) }
        return DeFiPositionProviders(explicitlyUnavailableRows: [
            DeFiHubPositionRow(
                id: "status:unchecked",
                feature: nil,
                kind: .status,
                title: NSLocalizedString(
                    "earn.positions.none_checked",
                    value: "Positions were not checked",
                    comment: ""
                ),
                subtitle: note
            )
        ])
    }
}
