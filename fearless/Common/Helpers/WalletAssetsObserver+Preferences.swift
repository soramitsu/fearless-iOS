import Foundation
import RobinHood
import SSFModels
import SoraKeystore
import UIKit

extension WalletAssetsObserverImpl {
    func checkNewAccounts(for wallet: MetaAccountModel) {
        let newAccounts = wallet.chainAccounts.subtracting(self.wallet.chainAccounts)
        self.wallet = wallet
        guard newAccounts.isNotEmpty else {
            return
        }
        scanAccountInfo(for: Array(newAccounts), wallet: wallet)
    }

    func loadCompleteCatalog(wallet: MetaAccountModel) async throws -> AssetDiscoveryChainCatalog {
        let catalog = try await chainCatalog.fetchCatalog()
        try Task.checkCancellation()
        guard catalog.isComplete else {
            throw AssetDiscoveryChainCatalogError.incomplete
        }
        AssetVisibilityPreferenceStore.migrateLegacyHides(
            wallet: wallet,
            chainAssets: catalog.chainAssets,
            catalogIsComplete: true
        )
        return catalog
    }

    func emptyAccountInfos(for chain: ChainModel) -> [ChainAssetId: AccountInfo?] {
        let mapped: [(ChainAssetId, AccountInfo?)] = chain
            .chainAssets
            .map { ($0.chainAssetId, nil) }
            .uniq(predicate: { $0.0 })
        return Dictionary(uniqueKeysWithValues: mapped)
    }

    func finishDiscovery(wallet: MetaAccountModel) {
        // Discovery only updates canonical visibility preferences and remote
        // balance caches. Re-saving its captured wallet can overwrite a newer
        // account migration (notably the asynchronously provisioned BTC key).
        markAsMigrated(wallet)
    }

    func updateCurrentWallet(
        with resultMap: [ChainModel: [ChainAssetId: AccountInfo?]],
        wallet: MetaAccountModel
    ) {
        // Scans update balances, not presentation intent. In particular, a
        // positive unverified holding must remain `.auto` in Detected assets
        // until the user explicitly chooses Show or Hide.
        let chains = resultMap.keys.map { $0 }
        setDefaultVisibilitiesIfNeeded(chains: chains, wallet: wallet)
    }

    func setDefaultVisibilitiesIfNeeded(
        chains: [ChainModel],
        wallet: MetaAccountModel
    ) {
        let chainAssets: [ChainAsset] = chains
            .map { $0.chainAssets }
            .reduce([], +)
        chainAssets.forEach { chainAsset in
            let isPinnedNative = chainAsset.chain.rank != nil && chainAsset.asset.isUtility
            let isSoraNexusXor = chainAsset.asset.isUtility
                && chainAsset.asset.symbol.caseInsensitiveCompare("XOR") == .orderedSame
                && chainAsset.chain.name.lowercased().contains("sora")
                && chainAsset.chain.name.lowercased().contains("nexus")

            guard isPinnedNative || isSoraNexusXor,
                  AssetVisibilityPreferenceStore.preference(
                      walletId: wallet.metaId,
                      assetKey: chainAsset.assetKey
                  ) == .auto else {
                return
            }

            AssetVisibilityPreferenceStore.setPreference(
                .shown,
                walletId: wallet.metaId,
                assetKey: chainAsset.assetKey
            )
            eventCenter.notify(
                with: AssetVisibilityPreferenceChangedEvent(
                    walletId: wallet.metaId,
                    assetKey: chainAsset.assetKey,
                    preference: .shown
                )
            )
        }
    }

    func markAsMigrated(_ wallet: MetaAccountModel) {
        let isFirstRunKey = createKeyForMigrated(wallet: wallet)
        userDefaultsStorage.set(value: true, for: isFirstRunKey)
    }

    func createKeyForMigrated(
        wallet: MetaAccountModel
    ) -> String {
        [
            "asset.management.should.migrate.wallet",
            wallet.metaId
        ].joined(separator: ":")
    }
}
