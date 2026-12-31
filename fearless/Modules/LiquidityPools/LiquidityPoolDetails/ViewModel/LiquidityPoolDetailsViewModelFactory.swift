import Foundation
import SSFPolkaswap
import SSFPools
import SSFModels
import SSFStorageQueryKit
import SoraFoundation

protocol LiquidityPoolDetailsViewModelFactory {
    func buildViewModel(
        liquidityPair: LiquidityPair,
        reserves: CachedStorageResponse<PolkaswapPoolReservesInfo>?,
        apyInfo: PoolApyInfo?,
        chain: ChainModel,
        locale: Locale,
        wallet: MetaAccountModel,
        accountPoolInfo: AccountPool?,
        input: LiquidityPoolDetailsInput
    ) -> LiquidityPoolDetailsViewModel?
}

final class LiquidityPoolDetailsViewModelFactoryDefault: LiquidityPoolDetailsViewModelFactory {
    private let modelFactory: LiquidityPoolsModelFactory
    private let assetBalanceFormatterFactory: AssetBalanceFormatterFactoryProtocol

    init(
        modelFactory: LiquidityPoolsModelFactory,
        assetBalanceFormatterFactory: AssetBalanceFormatterFactoryProtocol
    ) {
        self.modelFactory = modelFactory
        self.assetBalanceFormatterFactory = assetBalanceFormatterFactory
    }

    func buildViewModel(
        liquidityPair: LiquidityPair,
        reserves: CachedStorageResponse<PolkaswapPoolReservesInfo>?,
        apyInfo: PoolApyInfo?,
        chain: ChainModel,
        locale: Locale,
        wallet: MetaAccountModel,
        accountPoolInfo: AccountPool?,
        input: LiquidityPoolDetailsInput
    ) -> LiquidityPoolDetailsViewModel? {
        let chainAssets = Array(chain.assets)
        guard
            let baseAsset = chainAssets.first(where: { $0.currencyId == liquidityPair.baseAssetId }),
            let targetAsset = chainAssets.first(where: { $0.currencyId == liquidityPair.targetAssetId }),
            let rewardAsset = chainAssets.first(where: { $0.currencyId == liquidityPair.rewardAssetId })
        else {
            return nil
        }

        let fiatFormatter = fiatFormatter(for: wallet.selectedCurrency, locale: locale)

        let baseAssetPrice = baseAsset.getPrice(for: wallet.selectedCurrency)
        let targetAssetPrice = targetAsset.getPrice(for: wallet.selectedCurrency)

        let reservesValue = modelFactory.buildReserves(
            pool: liquidityPair,
            chain: chain,
            reservesInfo: reserves?.value,
            baseAssetPrice: baseAssetPrice,
            targetAssetPrice: targetAssetPrice
        )
        let reservesString = reserves.map { _ in
            reservesValue.flatMap { fiatFormatter.stringFromDecimal($0) } ?? DeFiAmountFormatting.unknown
        }

        let tokenPairsIconViewModel = PolkaswapDoubleSymbolViewModel(
            leftViewModel: RemoteImageViewModel(url: baseAsset.icon),
            rightViewModel: RemoteImageViewModel(url: targetAsset.icon),
            leftShadowColor: HexColorConverter.hexStringToUIColor(hex: baseAsset.color)?.cgColor,
            rightShadowColor: HexColorConverter.hexStringToUIColor(hex: targetAsset.color)?.cgColor
        )

        let baseAssetViewModel = accountPoolInfo?.baseAssetPooled.map {
            pooledViewModel(amount: $0, asset: baseAsset, price: baseAssetPrice, wallet: wallet, locale: locale)
        }
        let targetAssetViewModel = accountPoolInfo?.targetAssetPooled.map {
            pooledViewModel(amount: $0, asset: targetAsset, price: targetAssetPrice, wallet: wallet, locale: locale)
        }
        let reservesViewModel = reservesString.flatMap { TitleMultiValueViewModel(title: $0, subtitle: nil) }
        let apyViewModel = apyInfo.map { TitleMultiValueViewModel(title: $0.displayText, subtitle: nil) }

        return LiquidityPoolDetailsViewModel(
            pairTitleLabelText: "\(baseAsset.symbol.uppercased()) / \(targetAsset.symbol.uppercased())",
            baseAssetName: baseAsset.symbol.uppercased(),
            targetAssetName: targetAsset.symbol.uppercased(),
            reservesViewModel: reservesViewModel,
            apyViewModel: apyViewModel,
            rewardTokenLabelText: rewardAsset.symbol.uppercased(),
            baseAssetViewModel: baseAssetViewModel,
            targetAssetViewModel: targetAssetViewModel,
            tokenPairIconsViewModel: tokenPairsIconViewModel,
            userPoolFieldsHidden: !input.isUserPool && accountPoolInfo == nil,
            rewardTokenIconViewModel: RemoteImageViewModel(url: rewardAsset.icon)
        )
    }

    private func fiatFormatter(
        for currency: Currency,
        locale: Locale
    ) -> TokenFormatter {
        let displayInfo = AssetBalanceDisplayInfo.forCurrency(currency)
        let tokenFormatter = assetBalanceFormatterFactory.createTokenFormatter(for: displayInfo, usageCase: .fiat)
        let tokenFormatterValue = tokenFormatter.value(for: locale)
        return tokenFormatterValue
    }

    /// A pooled amount too small to show must not read as zero: the position still exists and can be removed.
    private func pooledViewModel(
        amount: Decimal,
        asset: AssetModel,
        price: PriceData?,
        wallet: MetaAccountModel,
        locale: Locale
    ) -> BalanceViewModelProtocol {
        let rate = price.flatMap { Decimal(string: $0.price, locale: Locale(identifier: "en_US_POSIX")) }
        return BalanceViewModel(
            amount: "\(DeFiAmountFormatting.detailedAmount(amount, locale: locale)) \(asset.symbolUppercased)",
            price: rate.map {
                DeFiAmountFormatting.fiat(amount * $0, currency: wallet.selectedCurrency, locale: locale)
            }
        )
    }
}
