import Foundation
import SSFModels

/// The migration boundary is a genesis hash, never a chain name or token symbol.
struct AssetHubStakingRoute: Equatable {
    let relayChainId: String
    let stakingChainId: String
    let nativeAssetId: String

    static let routes = [
        AssetHubStakingRoute(
            relayChainId: "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3",
            stakingChainId: "68d56f15f85d3136970ec16946040bc1752654e906147f7e43e9d539d7c3de2f",
            nativeAssetId: "887a17c7-1370-4de0-97dd-5422e294fa75"
        ),
        AssetHubStakingRoute(
            relayChainId: "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe",
            stakingChainId: "48239ef607d7928874027a43a67689209727dfb3d3dc5e5b03a39bdc2eda771a",
            nativeAssetId: "1e0c2ec6-935f-49bd-a854-5e12ee6c9f1b"
        ),
        AssetHubStakingRoute(
            relayChainId: "e143f23803ac50e8f6f8e62695d1ce9e4e1d68aa36c1cd2cfd15340213f3423e",
            stakingChainId: "67f9723393ef76214df0118c34bbbd3dbebc8ed46a10973a8c969d48fe7598c9",
            nativeAssetId: "a3868e1b-922e-42d4-b73e-b41712f0843c"
        )
    ]

    static func staking(on chainId: String) -> AssetHubStakingRoute? {
        routes.first { $0.stakingChainId == chainId }
    }

    static func migrating(_ chainId: String) -> AssetHubStakingRoute? {
        routes.first { $0.relayChainId == chainId }
    }

    static func selectedAsset(_ identifier: ChainAssetId, in chains: [ChainModel]) throws -> ChainAsset {
        let route = migrating(identifier.chainId)
        let targetId = route?.stakingChainId ?? identifier.chainId
        let assetId = route?.nativeAssetId ?? identifier.assetId
        // A saved non-native asset must never be silently changed into the staking token.
        guard route == nil || route?.nativeAssetId == identifier.assetId,
              let chain = chains.first(where: { $0.chainId == targetId && !$0.disabled }),
              let asset = chain.assets.first(where: { $0.id == assetId && $0.staking != nil }) else {
            throw StakingServiceFactoryError.stakingUnavailable
        }
        return ChainAsset(chain: chain, asset: asset)
    }

    static func applying(to chains: [ChainModel]) -> [ChainModel] {
        var result = chains
        if let westend = routes.last,
           !result.contains(where: { $0.chainId == westend.stakingChainId }),
           let relay = result.first(where: { $0.chainId == westend.relayChainId }),
           let asset = relay.assets.first(where: { $0.id == westend.nativeAssetId && $0.isUtility }),
           let endpoint = URL(string: "wss://asset-hub-westend-rpc.n.dwellir.com"),
           let fallback = URL(string: "wss://westend-asset-hub-rpc.polkadot.io") {
            result.append(westend.makeTestChain(relay: relay, asset: asset, endpoint: endpoint, fallback: fallback))
        }
        return result.map { chain in
            let hubRoute = staking(on: chain.chainId)
            let relayRoute = migrating(chain.chainId)
            guard hubRoute != nil || relayRoute != nil else { return chain }
            let assets = Set(chain.assets.map { asset -> AssetModel in
                if let route = hubRoute, chain.parentId == route.relayChainId,
                   asset.id == route.nativeAssetId, asset.isUtility, asset.type == .normal {
                    return replacingStaking(asset, with: .relayChain)
                }
                if relayRoute != nil { return replacingStaking(asset, with: nil) }
                return asset
            })
            let identity = hubRoute.flatMap { route in
                chains.first(where: { $0.chainId == route.relayChainId })?.identityChain
            } ?? chain.identityChain
            return copying(chain, assets: assets, identityChain: identity)
        }
    }

    /// Portable metadata defines these known runtimes; an absent catalogue entry is not a missing schema.
    static func runtimeTypes(for chainId: String, existing: Data?) -> Data? {
        if let existing = existing { return existing }
        guard staking(on: chainId) != nil else { return nil }
        return Data("{\"runtime_id\":0,\"versioning\":[],\"types\":{}}".utf8)
    }

    private func makeTestChain(
        relay: ChainModel, asset: AssetModel, endpoint: URL, fallback: URL
    ) -> ChainModel {
        ChainModel(
            rank: relay.rank, disabled: relay.disabled, chainId: stakingChainId,
            parentId: relayChainId, paraId: "1000", name: "Westend Asset Hub", assets: [asset],
            xcm: nil, nodes: [
                ChainNodeModel(url: endpoint, name: "Dwellir", apikey: nil),
                ChainNodeModel(url: fallback, name: "Parity", apikey: nil)
            ], addressPrefix: 42, icon: relay.icon, options: [.testnet, .utilityFeePayment],
            iosMinAppVersion: nil, identityChain: relayChainId
        )
    }

    private static func copying(_ chain: ChainModel, assets: Set<AssetModel>, identityChain: String?) -> ChainModel {
        ChainModel(
            rank: chain.rank, disabled: chain.disabled, chainId: chain.chainId,
            parentId: chain.parentId, paraId: chain.paraId, name: chain.name, assets: assets,
            xcm: chain.xcm, nodes: chain.nodes, addressPrefix: chain.addressPrefix, types: chain.types,
            icon: chain.icon, options: chain.options, externalApi: chain.externalApi,
            selectedNode: chain.selectedNode, customNodes: chain.customNodes,
            iosMinAppVersion: chain.iosMinAppVersion, identityChain: identityChain
        )
    }

    private static func replacingStaking(_ asset: AssetModel, with staking: RawStakingType?) -> AssetModel {
        AssetModel(
            id: asset.id, name: asset.name, symbol: asset.symbol, precision: asset.precision,
            icon: asset.icon, price: asset.price, fiatDayChange: asset.fiatDayChange,
            currencyId: asset.currencyId, existentialDeposit: asset.existentialDeposit,
            color: asset.color, isUtility: asset.isUtility, isNative: asset.isNative, staking: staking,
            purchaseProviders: asset.purchaseProviders, type: asset.type, ethereumType: asset.ethereumType,
            priceProvider: asset.priceProvider, coingeckoPriceId: asset.coingeckoPriceId
        )
    }
}
