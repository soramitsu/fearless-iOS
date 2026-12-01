import Foundation
import RobinHood
import SSFModels
import SoraKeystore
import UIKit

enum AssetPreference: String, Codable {
    case auto
    case shown
    case hidden
}

struct AssetVisibilityPreferenceChangedEvent: EventProtocol, Equatable {
    let walletId: MetaAccountId
    let assetKey: AssetKey
    let preference: AssetPreference

    func accept(visitor: EventVisitorProtocol) {
        visitor.processAssetVisibilityPreferenceChanged(event: self)
    }
}

enum AssetVisibilityPreferenceStore {
    private static let prefix = "asset.presentation.explicit.hidden"
    private static let migrationPrefix = "asset.presentation.asset_key.migrated"
    private static let migrationLock = NSLock()

    static func setExplicitlyHidden(
        _ hidden: Bool,
        walletId: String,
        chainAsset: ChainAsset,
        userDefaults: UserDefaults = .standard
    ) {
        setPreference(
            hidden ? .hidden : .shown,
            walletId: walletId,
            assetKey: chainAsset.assetKey,
            userDefaults: userDefaults
        )
    }

    static func isExplicitlyHidden(
        walletId: String,
        chainAsset: ChainAsset,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        preference(
            walletId: walletId,
            assetKey: chainAsset.assetKey,
            userDefaults: userDefaults
        ) == .hidden
    }

    static func isSelectable(
        walletId: String,
        chainAsset: ChainAsset,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        switch preference(
            walletId: walletId,
            assetKey: chainAsset.assetKey,
            userDefaults: userDefaults
        ) {
        case .hidden:
            return false
        case .shown:
            return true
        case .auto:
            return AssetTrustResolver.metadataTrust(
                for: chainAsset,
                userDefaults: userDefaults
            ).trust == .verified
        }
    }

    static func setExplicitlyHidden(
        _ hidden: Bool,
        walletId: String,
        assetId: String,
        userDefaults: UserDefaults = .standard
    ) {
        setPreference(
            hidden ? .hidden : .shown,
            walletId: walletId,
            assetId: assetId,
            userDefaults: userDefaults
        )
    }

    static func isExplicitlyHidden(
        walletId: String,
        assetId: String,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        preference(walletId: walletId, assetId: assetId, userDefaults: userDefaults) == .hidden
    }

    static func setPreference(
        _ preference: AssetPreference,
        walletId: String,
        assetId: String,
        userDefaults: UserDefaults = .standard
    ) {
        let storageKey = key(walletId: walletId, assetId: assetId)
        if preference == .auto {
            userDefaults.removeObject(forKey: storageKey)
        } else {
            userDefaults.set(preference.rawValue, forKey: storageKey)
        }
    }

    static func setPreference(
        _ preference: AssetPreference,
        walletId: String,
        assetKey: AssetKey,
        userDefaults: UserDefaults = .standard
    ) {
        let storageKey = key(walletId: walletId, assetKey: assetKey)
        if preference == .auto {
            userDefaults.removeObject(forKey: storageKey)
        } else {
            userDefaults.set(preference.rawValue, forKey: storageKey)
        }
    }

    static func preference(
        walletId: String,
        assetId: String,
        userDefaults: UserDefaults = .standard
    ) -> AssetPreference {
        let storageKey = key(walletId: walletId, assetId: assetId)
        if let rawValue = userDefaults.string(forKey: storageKey),
           let preference = AssetPreference(rawValue: rawValue) {
            return preference
        }

        // Migrate the previous boolean tombstone in place.
        if let legacyValue = userDefaults.object(forKey: storageKey) as? Bool {
            let preference: AssetPreference = legacyValue ? .hidden : .shown
            userDefaults.set(preference.rawValue, forKey: storageKey)
            return preference
        }

        return .auto
    }

    static func preference(
        walletId: String,
        assetKey: AssetKey,
        userDefaults: UserDefaults = .standard
    ) -> AssetPreference {
        let storageKey = key(walletId: walletId, assetKey: assetKey)
        if let rawValue = userDefaults.string(forKey: storageKey),
           let preference = AssetPreference(rawValue: rawValue) {
            return preference
        }

        return .auto
    }

    static func migrateLegacyHides(
        wallet: MetaAccountModel,
        chainAssets: [ChainAsset],
        catalogIsComplete: Bool,
        userDefaults: UserDefaults = .standard
    ) {
        guard catalogIsComplete else {
            return
        }

        migrationLock.lock()
        defer { migrationLock.unlock() }

        let migrationKey = [migrationPrefix, wallet.metaId].joined(separator: ":")
        guard !userDefaults.bool(forKey: migrationKey) else {
            return
        }

        wallet.assetsVisibility.forEach { visibility in
            // Take one immutable snapshot of every canonical asset represented
            // by the legacy row/group. Once the marker below is written, assets
            // discovered later never consult the legacy identifier again.
            let candidates = chainAssets.filter {
                $0.identifier == visibility.assetId ||
                    $0.asset.id.caseInsensitiveCompare(visibility.assetId) == .orderedSame ||
                    $0.asset.canonicalAssetId.caseInsensitiveCompare(visibility.assetId) == .orderedSame ||
                    $0.asset.symbol.caseInsensitiveCompare(visibility.assetId) == .orderedSame ||
                    $0.asset.name.caseInsensitiveCompare(visibility.assetId) == .orderedSame
            }

            Dictionary(grouping: candidates, by: \.assetKey)
                .compactMapValues(\.first)
                .values
                .forEach {
                    guard userDefaults.object(forKey: key(walletId: wallet.metaId, assetKey: $0.assetKey)) == nil
                    else { return }
                    setPreference(
                        visibility.hidden ? .hidden : .shown,
                        walletId: wallet.metaId,
                        assetKey: $0.assetKey,
                        userDefaults: userDefaults
                    )
                }
        }
        userDefaults.set(true, forKey: migrationKey)
    }

    private static func key(walletId: String, assetId: String) -> String {
        [prefix, walletId, assetId].joined(separator: ":")
    }

    private static func key(walletId: String, assetKey: AssetKey) -> String {
        [
            prefix,
            walletId,
            assetKey.ecosystem,
            assetKey.chainId,
            assetKey.assetId
        ].joined(separator: ":")
    }
}
