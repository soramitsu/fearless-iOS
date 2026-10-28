import Foundation
import RobinHood
import SSFModels
import SoraKeystore
import UIKit

struct DailyAssetDiscoveryScheduler {
    static let defaultInterval: TimeInterval = 24 * 60 * 60
    static let defaultMaximumNetworks = 24

    private let userDefaults: UserDefaults
    private let interval: TimeInterval
    private let maximumNetworks: Int

    init(
        userDefaults: UserDefaults = .standard,
        interval: TimeInterval = Self.defaultInterval,
        maximumNetworks: Int = Self.defaultMaximumNetworks
    ) {
        self.userDefaults = userDefaults
        self.interval = interval
        self.maximumNetworks = maximumNetworks
    }

    func isDue(walletId: MetaAccountId, now: Date = Date()) -> Bool {
        guard let lastAttempt = userDefaults.object(forKey: key(walletId)) as? Date else {
            return true
        }

        return now.timeIntervalSince(lastAttempt) >= interval
    }

    func markAttempt(walletId: MetaAccountId, now: Date = Date()) {
        userDefaults.set(now, forKey: key(walletId))
    }

    func clearAttempt(walletId: MetaAccountId) {
        userDefaults.removeObject(forKey: key(walletId))
    }

    func eligibleChains(
        from chains: [ChainModel],
        wallet: MetaAccountModel,
        includeTestnets: Bool = false
    ) -> [ChainModel] {
        guard maximumNetworks > 0 else {
            return []
        }

        let candidates = chains
            .filter { chain in
                (includeTestnets || !chain.isTestnet) &&
                    wallet.fetch(for: chain.accountRequest()) != nil
            }
            .sorted { $0.chainId < $1.chainId }
            .uniq(predicate: { $0.chainId })

        guard candidates.isNotEmpty else {
            return []
        }

        let cursor = userDefaults.integer(forKey: cursorKey(wallet.metaId)) % candidates.count
        let ordered = Array(candidates[cursor...]) + Array(candidates[..<cursor])
        let selected = Array(ordered.prefix(maximumNetworks))

        // A bounded sweep must eventually visit every eligible network. Persist the
        // next starting point per wallet instead of repeatedly scanning the first 24.
        let nextCursor = (cursor + selected.count) % candidates.count
        userDefaults.set(nextCursor, forKey: cursorKey(wallet.metaId))

        return selected
    }

    private func key(_ walletId: MetaAccountId) -> String {
        ["portfolio.discovery.daily.last_attempt", walletId].joined(separator: ":")
    }

    private func cursorKey(_ walletId: MetaAccountId) -> String {
        ["portfolio.discovery.daily.cursor", walletId].joined(separator: ":")
    }
}

struct AssetDiscoveryChainCatalog {
    let chains: [ChainModel]
    let isComplete: Bool

    var chainAssets: [ChainAsset] {
        chains.flatMap(\.chainAssets)
    }

    func productionChains(
        wallet: MetaAccountModel,
        optedInTestnetIds: Set<ChainModel.Id> = []
    ) -> [ChainModel] {
        chains
            .filter { chain in
                (!chain.isTestnet || optedInTestnetIds.contains(chain.chainId)) &&
                    wallet.fetch(for: chain.accountRequest()) != nil
            }
            .uniq(predicate: { $0.chainId })
    }
}

protocol AssetDiscoveryChainCatalogProviding {
    /// Returns every persisted registry row, including disabled networks.
    /// A successful unfiltered repository read is a complete migration snapshot;
    /// presentation/network activation is deliberately not an input.
    func fetchCatalog() async throws -> AssetDiscoveryChainCatalog
}

final class RepositoryAssetDiscoveryChainCatalog: AssetDiscoveryChainCatalogProviding {
    private let chainRepository: AsyncAnyRepository<ChainModel>

    init(
        chainRepository: AsyncAnyRepository<ChainModel> = AsyncAnyRepository(
            ChainRepositoryFactory().createAsyncRepository()
        )
    ) {
        self.chainRepository = chainRepository
    }

    func fetchCatalog() async throws -> AssetDiscoveryChainCatalog {
        let chains = try await chainRepository.fetchAll()
        return AssetDiscoveryChainCatalog(
            chains: chains.uniq(predicate: { $0.chainId }),
            isComplete: true
        )
    }
}

enum AssetDiscoveryChainCatalogError: Error {
    case incomplete
}

enum AssetDiscoveryTrigger: String, Equatable {
    case walletCreatedOrImported
    case accountAdded
    case registryUpdated
    case pullToRefresh
    case dailySweep
}

struct AssetDiscoveryScanResult {
    let trigger: AssetDiscoveryTrigger
    let accountInfosByChain: [ChainModel: [ChainAssetId: AccountInfo?]]
    let failedChainIds: Set<ChainModel.Id>
}

/// Discovery owns background balance/catalog scans. Its contract deliberately
/// has no search, selected-network, visibility, or feature-activation input, so
/// presentation state cannot suppress synchronization.
protocol AssetDiscoveryService {
    func scan(
        wallet: MetaAccountModel,
        chains: [ChainModel],
        includeTestnets: Bool,
        trigger: AssetDiscoveryTrigger
    ) async -> AssetDiscoveryScanResult
}

final class AssetDiscoveryServiceAdapter: AssetDiscoveryService {
    private let accountInfoRemote: AccountInfoRemoteService
    private let userDefaults: UserDefaults

    init(
        accountInfoRemote: AccountInfoRemoteService,
        userDefaults: UserDefaults = .standard
    ) {
        self.accountInfoRemote = accountInfoRemote
        self.userDefaults = userDefaults
    }

    func scan(
        wallet: MetaAccountModel,
        chains: [ChainModel],
        includeTestnets: Bool,
        trigger: AssetDiscoveryTrigger
    ) async -> AssetDiscoveryScanResult {
        let chains = chains
            .filter { (includeTestnets || !$0.isTestnet) && wallet.fetch(for: $0.accountRequest()) != nil }
            .uniq(predicate: { $0.chainId })

        let responses = await withTaskGroup(
            of: (ChainModel, Result<[ChainAssetId: AccountInfo?], Error>)?.self,
            returning: [(ChainModel, Result<[ChainAssetId: AccountInfo?], Error>)].self
        ) { group in
            chains.forEach { chain in
                group.addTask {
                    await self.scanChain(chain, wallet: wallet)
                }
            }

            var values: [(ChainModel, Result<[ChainAssetId: AccountInfo?], Error>)] = []
            for await value in group {
                if let value { values.append(value) }
            }
            return values
        }

        var accountInfosByChain = [ChainModel: [ChainAssetId: AccountInfo?]]()
        var failedChainIds = Set<ChainModel.Id>()
        responses.forEach { chain, result in
            switch result {
            case let .success(accountInfos):
                accountInfosByChain[chain] = accountInfos
            case .failure:
                failedChainIds.insert(chain.chainId)
                if let lastKnownProvider = accountInfoRemote as? AccountInfoLastKnownBalanceProviding {
                    let retained = lastKnownProvider.lastKnownAccountInfos(
                        for: chain,
                        wallet: wallet
                    )
                    if retained.isNotEmpty {
                        accountInfosByChain[chain] = retained
                    }
                }
            }
        }
        return AssetDiscoveryScanResult(
            trigger: trigger,
            accountInfosByChain: accountInfosByChain,
            failedChainIds: failedChainIds
        )
    }

    private func scanChain(
        _ chain: ChainModel,
        wallet: MetaAccountModel
    ) async -> (ChainModel, Result<[ChainAssetId: AccountInfo?], Error>)? {
        guard !Task.isCancelled else { return nil }
        NetworkScanStateStore.markAttempt(
            for: chain,
            walletId: wallet.metaId,
            userDefaults: userDefaults
        )
        do {
            let values = try await accountInfoRemote.fetchAccountInfos(
                for: chain,
                wallet: wallet
            )
            try Task.checkCancellation()
            NetworkScanStateStore.markSuccess(
                for: chain,
                walletId: wallet.metaId,
                userDefaults: userDefaults
            )
            return (chain, .success(values))
        } catch {
            guard !(error is CancellationError), !Task.isCancelled else { return nil }
            NetworkScanStateStore.markFailure(
                for: chain,
                walletId: wallet.metaId,
                userDefaults: userDefaults
            )
            return (chain, .failure(error))
        }
    }
}
