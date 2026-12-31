import Foundation
import WalletCore

/// A handful of the tokens Polkaswap lists, with their real asset IDs.
enum PreviewSwapTokens {
    static let listed: [PolkaswapAsset] = PolkaswapAsset.builtIns + [
        ("0x0200070000000000000000000000000000000000000000000000000000000000", "ETH", "Ether"),
        ("0x0083a6b3fbc6edae06f115c8953ddd7cbfba0b74579d6ea190f96853073b76f4", "USDT", "Tether"),
        ("0x0200060000000000000000000000000000000000000000000000000000000000", "DAI", "Dai"),
        ("0x02000c0000000000000000000000000000000000000000000000000000000000", "KUSD", "Kensetsu Dollar"),
        ("0x0200080000000000000000000000000000000000000000000000000000000000", "XSTUSD", "SORA Synthetic USD"),
        ("0x008bcfd2387d3fc453333557eecb0efe59fcba128769b2feefdd306e98e66440", "CERES", "Ceres"),
        ("0x0003b1dbee890acfb1b3bc12d1bb3b4295f52755423f84d1751b2545cebf000b", "DOT", "Polkadot"),
        ("0x00117b0fa73c4672e03a7d9d774e3b3f91beb893e93d9a8d0430295f44225db8", "KSM", "Kusama")
    ].compactMap { PolkaswapAsset(id: $0.0, symbol: $0.1, name: $0.2, decimals: 18) }

    static let held: [AssetID: String] = [
        PolkaswapAsset.xor.assetID: "12.75", PolkaswapAsset.val.assetID: "1840.25", PolkaswapAsset.pswap.assetID: "52000"
    ]

    /// Sample worth of one token, in XOR.
    static func rate(_ asset: PolkaswapAsset) -> Decimal {
        switch asset.symbol {
        case "XOR": return 1
        case "VAL": return 1 / 965
        case "PSWAP": return 1 / 31_500
        case "ETH": return 480
        case "DOT", "CERES": return 1
        case "KSM": return 4
        default: return Decimal(string: "0.15") ?? 1
        }
    }
}

/// Swaps at fixed sample rates: 0.3 % price impact, 0.6 % pool fee, always confirmed.
struct PreviewPolkaswapService: PolkaswapServicing {
    let store: PreviewStore

    func cachedAssets() async -> [PolkaswapAsset] { PreviewSwapTokens.listed }

    func assets(refresh _: Bool) async -> [PolkaswapAsset] {
        await store.pause()
        return PreviewSwapTokens.listed
    }

    func quote(_ request: PolkaswapRequest) async throws -> PolkaswapQuote {
        await store.pause()
        let without = request.amount.decimalValue * PreviewSwapTokens.rate(request.input) / PreviewSwapTokens.rate(request.output)
        let expected = without * 997 / 1_000
        let route = [request.input.id] + (request.input == .xor || request.output == .xor ? [] : [PolkaswapAsset.xor.id]) + [request.output.id]
        return PolkaswapQuote(
            id: UUID(), request: request, expectedOutput: try Self.amount(expected),
            minimumOutput: try Self.amount(expected * Decimal(10_000 - Int(request.slippageBps)) / 10_000),
            networkFee: PreviewCatalog.amount("0.0007", 18), expiresAt: Date().addingTimeInterval(90),
            outputWithoutImpact: try Self.amount(without),
            liquidityFees: [PolkaswapFee(asset: request.input, amount: try Self.amount(request.amount.decimalValue * 6 / 1_000))], route: route
        )
    }

    func submit(_: PolkaswapQuote, approval: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error> {
        if case .password(let text) = approval, text != store.scenario.password { throw WalletError.wrongPassword }
        return AsyncThrowingStream { continuation in
            Task {
                let hash = "0x" + String(repeating: "5a", count: 32)
                for event in [TransferProgress.signed, .broadcast(hash: hash, explorerURL: nil), .included(blockHash: nil), .finalized] {
                    await store.pause(scale: 3)
                    continuation.yield(event)
                }
                continuation.finish()
            }
        }
    }

    private static func amount(_ value: Decimal) throws -> TokenAmount {
        var source = value, rounded = Decimal()
        NSDecimalRound(&rounded, &source, 18, .down)
        guard let amount = TokenAmount(decimalString: rounded.formatted(.number.grouping(.never).precision(.fractionLength(0...18))
            .locale(Locale(identifier: "en_US_POSIX"))), decimals: 18, locale: Locale(identifier: "en_US_POSIX")) else { throw WalletError.unsupportedAsset }
        return amount
    }
}

struct PreviewSwapCatalog: ChainCatalogServicing {
    let base: PreviewCatalogService

    func chains() async -> [Chain] { await base.chains() }

    func assets() async -> [Asset] {
        await base.assets() + PreviewSwapTokens.listed.filter { !$0.assetID.isNative }.map {
            Asset(id: $0.assetID, symbol: $0.symbol, name: $0.name, decimals: $0.decimals, kind: .substrateAsset(id: $0.id),
                  priceID: "swap:" + $0.symbol)
        }
    }
}

/// Prices the swap tokens at the same sample rates, with XOR at two dollars.
struct PreviewSwapPrices: PriceServicing {
    let base: PreviewPriceService

    func prices(for priceIDs: Set<String>, in currency: FiatCurrency) async throws -> [String: AssetPrice] {
        var result = try await base.prices(for: priceIDs, in: currency)
        let dollar = PreviewSampleData.usdRates[currency.code] ?? 1
        for token in PreviewSwapTokens.listed {
            let id = token == .xor ? "sora" : "swap:" + token.symbol
            guard priceIDs.contains(id) else { continue }
            result[id] = AssetPrice(priceID: id, currency: currency, value: 2 * dollar * PreviewSwapTokens.rate(token), change24h: 0)
        }
        return result
    }
}

struct PreviewSwapBalances: BalanceServicing {
    let base: PreviewBalanceService

    func balances(of walletID: WalletID, assets: [AssetID]) async -> [AssetID: Result<AssetBalance, WalletError>] {
        let tokens = Set(PreviewSwapTokens.listed.map(\.assetID))
        var result = await base.balances(of: walletID, assets: assets.filter { !tokens.contains($0) })
        for id in assets where tokens.contains(id) {
            let total = PreviewCatalog.amount(PreviewSwapTokens.held[id] ?? "0", 18)
            result[id] = .success(AssetBalance(assetID: id, total: total, transferable: total, locked: .zero(decimals: 18)))
        }
        return result
    }
}
