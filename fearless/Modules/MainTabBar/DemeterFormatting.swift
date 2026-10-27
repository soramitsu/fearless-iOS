import BigInt
import Foundation
import SSFModels

enum DemeterFormatting {
    static func asset(for id: String, in chain: ChainModel) -> AssetModel? {
        chain.assets.first { $0.canonicalAssetId.caseInsensitiveCompare(id) == .orderedSame }
    }

    static func symbol(for id: String, in chain: ChainModel) -> String {
        asset(for: id, in: chain)?.symbol ?? abbreviated(id)
    }

    static func precision(for id: String, in chain: ChainModel) -> UInt16 {
        asset(for: id, in: chain)?.precision ?? DemeterConstants.fixedPrecision
    }

    static func natural(_ planks: String, assetId: String, chain: ChainModel) -> Decimal? {
        guard !planks.isEmpty, let value = BigUInt(planks, radix: 10) else { return nil }
        return Decimal.fromSubstrateAmount(value, precision: Int16(precision(for: assetId, in: chain)))
    }

    static func naturalString(_ planks: String, assetId: String, chain: ChainModel) -> String {
        natural(planks, assetId: assetId, chain: chain).map {
            NSDecimalNumber(decimal: $0).stringValue
        } ?? planks
    }

    static func tvl(pool: DemeterPool, wallet: MetaAccountModel, chain: ChainModel) -> Decimal? {
        guard let amount = natural(pool.totalTokensInPool, assetId: pool.identity.poolAssetId, chain: chain),
              let price = asset(for: pool.identity.poolAssetId, in: chain)?
              .getPrice(for: wallet.selectedCurrency)?.price,
              let priceDecimal = Decimal(string: price) else { return nil }
        return amount * priceDecimal
    }

    static func apr(
        pool: DemeterPool,
        token: DemeterRewardToken?,
        wallet: MetaAccountModel,
        chain: ChainModel
    ) -> Decimal? {
        guard let token else { return nil }
        guard let totalMultiplier = BigUInt(
            pool.identity.isFarm ? token.farmsTotalMultiplier : token.stakingTotalMultiplier,
            radix: 10
        ), totalMultiplier > .zero,
        let poolMultiplier = BigUInt(pool.multiplier, radix: 10),
        let tokenPerBlock = BigUInt(token.tokenPerBlock, radix: 10),
        let allocation = BigUInt(
            pool.identity.isFarm ? token.farmsAllocation : token.stakingAllocation,
            radix: 10
        ) else { return nil }
        let divisor = BigUInt(10).power(Int(DemeterConstants.fixedPrecision)) * totalMultiplier
        let emission = tokenPerBlock * allocation * poolMultiplier / divisor
        guard let annual = Decimal.fromSubstrateAmount(
            emission,
            precision: Int16(precision(for: pool.identity.rewardAssetId, in: chain))
        ),
            let tvl = tvl(pool: pool, wallet: wallet, chain: chain), tvl > .zero,
            let rewardPrice = asset(for: pool.identity.rewardAssetId, in: chain)?
            .getPrice(for: wallet.selectedCurrency)?.price,
            let rewardPriceDecimal = Decimal(string: rewardPrice) else { return nil }
        return annual * DemeterConstants.blocksPerYear * rewardPriceDecimal / tvl * 100
    }

    private static func abbreviated(_ id: String) -> String {
        guard id.count > 12 else { return id }
        return "\(id.prefix(6))…\(id.suffix(4))"
    }
}
