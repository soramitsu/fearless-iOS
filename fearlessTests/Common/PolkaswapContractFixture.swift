import Foundation
import SSFModels
@testable import fearless

struct PolkaswapContractFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let chain: ChainModel
    let from: ChainAsset
    let toAsset: ChainAsset
    let native: ChainAsset

    init() {
        let assets = [
            Self.asset(id: "xor", precision: 2),
            Self.asset(id: "aaa", precision: 3),
            Self.asset(id: "bbb", precision: 4)
        ]
        chain = ChainModel(
            rank: nil, disabled: false, chainId: "swap-chain", paraId: nil, name: "SORA",
            assets: Set(assets), xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            iosMinAppVersion: nil, identityChain: nil
        )
        native = ChainAsset(chain: chain, asset: assets[0])
        from = ChainAsset(chain: chain, asset: assets[1])
        toAsset = ChainAsset(chain: chain, asset: assets[2])
    }

    var factory: PolkaswapAdjustmentViewModelFactory {
        PolkaswapAdjustmentViewModelFactory(
            wallet: wallet, xorChainAsset: native, assetBalanceFormatterFactory: AssetBalanceFormatterFactory()
        )
    }

    var settings: PolkaswapRemoteSettings {
        PolkaswapRemoteSettings(
            version: "test", availableDexIds: [PolkaswapDex(name: "XOR", code: 0, assetId: "xor")],
            availableSources: [.smart, .xyk, .tbc], forceSmartIds: [], xstusdId: "xstusd"
        )
    }

    func params(amount: String = "2000", variant: SwapVariant = .desiredInput) -> PolkaswapQuoteParams {
        PolkaswapQuoteParams(
            fromAssetId: "aaa", toAssetId: "bbb", amount: amount,
            swapVariant: variant, liquiditySources: [], filterMode: .disabled
        )
    }

    func quote(amount: String, dex: UInt32 = 0) -> SwapValues {
        SwapValues(dexId: dex, amount: amount, rewards: [])
    }

    func details(
        fromAmount: Decimal = 2, toAmount: Decimal = 3,
        variant: SwapVariant = .desiredInput, slip: Float = 0.5,
        dexes: [PolkaswapDex]? = nil
    ) -> PolkaswapAdjustmentDetailsViewModel? {
        factory.createDetailsViewModel(
            with: SwapQuoteAmounts(
                bestQuote: SubstrateSwapValues(dexId: 0, amount: 30000, rewards: []),
                fromAmount: fromAmount,
                toAmount: toAmount
            ),
            swapToChainAsset: toAsset, swapFromChainAsset: from, swapVariant: variant,
            availableDexIds: dexes ?? settings.availableDexIds, slippadgeTolerance: slip,
            locale: Locale(identifier: "en_US")
        )
    }

    private static func asset(id: String, precision: UInt16) -> AssetModel {
        AssetModel(
            id: id, name: id.uppercased(), symbol: id.uppercased(), precision: precision, icon: nil,
            currencyId: id, existentialDeposit: nil, color: nil, isUtility: id == "xor", isNative: id == "xor",
            staking: nil, purchaseProviders: nil, type: nil, ethereumType: nil, priceProvider: nil,
            coingeckoPriceId: nil
        )
    }
}
