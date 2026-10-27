import SSFModels
import SSFPools
import XCTest
@testable import fearless

struct DeFiPositionFactoryFixture {
    let chain: ChainModel
    let baseId = "0x0200000000000000000000000000000000000000000000000000000000000000"
    let targetId = "0x0200040000000000000000000000000000000000000000000000000000000000"

    init() {
        chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: PolkamarktConstants.soraChainId,
            paraId: nil,
            name: "SORA",
            assets: [],
            xcm: nil,
            nodes: [],
            addressPrefix: 69,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        chain.assets = [asset("base-row", currency: baseId, symbol: "XOR", precision: 2),
                        asset("target-row", currency: targetId, symbol: "USD", precision: 3)]
    }

    func asset(_ id: String, currency: String, symbol: String, precision: UInt16) -> AssetModel {
        AssetModel(
            id: id,
            name: symbol,
            symbol: symbol,
            precision: precision,
            icon: nil,
            currencyId: currency,
            existentialDeposit: nil,
            color: nil,
            isUtility: id == "base-row",
            isNative: id == "base-row",
            staking: nil,
            purchaseProviders: nil,
            type: nil,
            ethereumType: nil,
            priceProvider: nil,
            coingeckoPriceId: nil
        )
    }

    var chainAsset: ChainAsset {
        ChainAsset(chain: chain, asset: asset("base-row", currency: baseId, symbol: "XOR", precision: 2))
    }

    func pool(
        id: String = "pool", owner: String = "owner", chainId: String? = nil,
        base: String? = nil, target: String? = nil,
        baseBalance: Decimal? = 1.25, targetBalance: Decimal? = 3.5, share: Decimal? = 0.75
    ) -> AccountPool {
        AccountPool(
            poolId: id,
            accountId: owner,
            chainId: chainId ?? chain.chainId,
            baseAssetId: base ?? baseId,
            targetAssetId: target ?? targetId,
            baseAssetPooled: baseBalance,
            targetAssetPooled: targetBalance,
            accountPoolShare: share
        )
    }

    func demeter(
        farm: Bool = true,
        pooled: String = "125",
        rewards: String = "3500"
    ) -> DemeterAccountPosition {
        DemeterAccountPosition(
            identity: DemeterPoolIdentity(
                baseAssetId: baseId,
                poolAssetId: baseId,
                rewardAssetId: targetId,
                isFarm: farm
            ),
            pooledTokens: pooled,
            rewards: rewards
        )
    }

    func market(shares: String = "1000000000000000000", paid: String = "0") throws -> PolkamarktPosition {
        try JSONDecoder().decode(PolkamarktPosition.self, from: JSONSerialization.data(withJSONObject: [
            "id": "position", "marketId": "42", "outcome": "yes", "shares": shares,
            "netCollateralPaid": paid, "status": "open"
        ]))
    }
}
