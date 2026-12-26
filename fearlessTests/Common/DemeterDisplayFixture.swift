@testable import fearless
import SSFModels
import UIKit
import XCTest

struct DemeterDisplayFixture {
    static let poolId = "0x" + String(repeating: "11", count: 32)
    static let rewardId = "0x" + String(repeating: "22", count: 32)
    static let baseId = "0x" + String(repeating: "00", count: 32)
    let wallet = AccountGenerator.generateMetaAccount().replacingCurrency(.defaultCurrency())
    let chain: ChainModel
    let poolAsset: AssetModel
    let rewardAsset: AssetModel

    init(catalogIds: Bool = false) {
        poolAsset = Self.asset(
            id: catalogIds ? "catalog-pool" : Self.poolId,
            currency: Self.poolId,
            symbol: "POOL",
            precision: 2
        )
        rewardAsset = Self.asset(
            id: catalogIds ? "catalog-reward" : Self.rewardId,
            currency: Self.rewardId,
            symbol: "REWARD",
            precision: 4
        )
        chain = ChainModel(
            rank: nil, disabled: false, chainId: "demeter-display", paraId: nil, name: "Sora Mainnet",
            assets: [poolAsset, rewardAsset], xcm: nil, nodes: [], addressPrefix: 69, icon: nil,
            iosMinAppVersion: nil, identityChain: nil
        )
        prices(currency: wallet.selectedCurrency.id, pool: "2", reward: "3")
    }

    static func asset(id: String, currency: String?, symbol: String, precision: UInt16) -> AssetModel {
        AssetModel(
            id: id, name: symbol, symbol: symbol, precision: precision, currencyId: currency,
            isUtility: false, isNative: false, type: .soraAsset,
            coingeckoPriceId: "demeter-display-" + symbol.lowercased()
        )
    }

    func prices(currency: String, pool: String, reward: String) {
        ExactAssetPriceCache.shared.upsert([
            PriceData(
                currencyId: currency,
                priceId: "demeter-display-pool",
                price: pool,
                fiatDayChange: nil,
                coingeckoPriceId: nil
            ),
            PriceData(
                currencyId: currency,
                priceId: "demeter-display-reward",
                price: reward,
                fiatDayChange: nil,
                coingeckoPriceId: nil
            )
        ])
    }

    func pool(
        farm: Bool = true,
        removed: Bool = false,
        total: String = "10000",
        multiplier: String = "2"
    ) -> DemeterPool {
        DemeterPool(
            identity: DemeterPoolIdentity(
                baseAssetId: Self.baseId,
                poolAssetId: Self.poolId,
                rewardAssetId: Self.rewardId,
                isFarm: farm
            ),
            multiplier: multiplier, depositFee: "0", isCore: false, totalTokensInPool: total,
            rewards: "20000", rewardsToBeDistributed: "30000", isRemoved: removed
        )
    }

    func reward(farmsMultiplier: String = "10") -> DemeterRewardToken {
        DemeterRewardToken(
            assetId: Self.rewardId, farmsTotalMultiplier: farmsMultiplier, stakingTotalMultiplier: "4",
            tokenPerBlock: "100", farmsAllocation: "500000000000000000",
            stakingAllocation: "1000000000000000000"
        )
    }

    var capabilities: DemeterRuntimeCapabilities {
        DemeterRuntimeCapabilities(
            palletAvailable: true,
            storage: ["Pools", "TokenInfos", "UserInfos"],
            calls: ["deposit", "withdraw", "get_rewards"]
        )
    }

    func controller(
        farm: Bool = true,
        removed: Bool = false,
        position: Bool = true,
        readOnly: Bool = false
    ) -> DemeterPoolDetailViewController {
        let pool = pool(farm: farm, removed: removed)
        let currentPosition = position ? DemeterAccountPosition(
            identity: pool.identity,
            pooledTokens: "125",
            rewards: "25000"
        ) : nil
        let currentCapabilities = readOnly ? DemeterRuntimeCapabilities(
            palletAvailable: true,
            storage: ["Pools", "TokenInfos"],
            calls: []
        ) : capabilities
        return DemeterPoolDetailViewController(
            wallet: wallet, chain: chain, pool: pool, token: reward(), position: currentPosition,
            capabilities: currentCapabilities, onMutation: {}
        )
    }

    func content(
        _ controller: DemeterPoolDetailViewController,
        section: Int,
        row: Int
    ) throws -> UIListContentConfiguration {
        let cell = controller.tableView(
            controller.tableView,
            cellForRowAt: IndexPath(row: row, section: section)
        )
        return try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
    }
}
