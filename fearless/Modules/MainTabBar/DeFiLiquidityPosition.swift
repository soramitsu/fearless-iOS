import Foundation
import SoraFoundation
import SSFModels
import SSFPools

/// Short amounts for positions. Values are rounded down, so a holding is never overstated, and an amount too
/// small to show says so instead of printing every digit or reading as zero.
enum DeFiAmountFormatting {
    /// For a value that has finished loading and still is not known. A placeholder that never stops reads as a fault.
    static let unknown = "—"
    static let smallestAmount = Decimal(sign: .plus, exponent: -4, significand: 1)
    static let smallestDetailedAmount = Decimal(sign: .plus, exponent: -8, significand: 1)
    static let smallestPercent = Decimal(sign: .plus, exponent: -2, significand: 1)
    static let smallestFiat = Decimal(sign: .plus, exponent: -2, significand: 1)

    static func amount(_ value: Decimal, locale: Locale) -> String {
        let fractionDigits = value >= 1000 ? 2 : 4
        return bounded(value, smallest: smallestAmount) {
            string($0, fractionDigits: fractionDigits, locale: locale)
        }
    }

    /// For a screen about one position, where there is room for more digits.
    static func detailedAmount(_ value: Decimal, locale: Locale) -> String {
        bounded(value, smallest: smallestDetailedAmount) { string($0, fractionDigits: 8, locale: locale) }
    }

    static func percent(_ value: Decimal, locale: Locale) -> String {
        bounded(value, smallest: smallestPercent) { "\(string($0, fractionDigits: 2, locale: locale))%" }
    }

    static func fiat(_ value: Decimal, currency: Currency, locale: Locale) -> String {
        bounded(value, smallest: smallestFiat) {
            currency.symbol + string($0, fractionDigits: 2, minimumFractionDigits: 2, locale: locale)
        }
    }

    private static func bounded(_ value: Decimal, smallest: Decimal, format: (Decimal) -> String) -> String {
        value > .zero && value < smallest ? "<\(format(smallest))" : format(value)
    }

    private static func string(
        _ value: Decimal,
        fractionDigits: Int,
        minimumFractionDigits: Int = 0,
        locale: Locale
    ) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = minimumFractionDigits
        formatter.maximumFractionDigits = fractionDigits
        formatter.roundingMode = .down
        return formatter.string(from: NSDecimalNumber(decimal: value)) ?? "\(value)"
    }
}

/// One SORA pool the account has liquidity in, with the exact values the chain gave.
struct DeFiLiquidityPosition: Equatable {
    let pool: AccountPool
    let baseAsset: ChainAsset
    let targetAsset: ChainAsset
    let baseAmount: Decimal
    let targetAmount: Decimal
    let sharePercent: Decimal

    /// Rounding on a full withdrawal leaves a few indivisible units behind. Nothing in such a position can be shown
    /// as an amount, so it is listed after the real ones.
    var isDust: Bool {
        baseAmount < DeFiAmountFormatting.smallestAmount && targetAmount < DeFiAmountFormatting.smallestAmount
    }

    /// Set only when the network lists another token under the same symbol, where the symbol alone could mislead.
    var ambiguousAssetIds: [String] {
        [baseAsset, targetAsset].filter { chainAsset in
            chainAsset.chain.assets.filter {
                $0.symbolUppercased == chainAsset.asset.symbolUppercased
            }.count > 1
        }.map(\.assetKey.assetId)
    }

    /// Nil unless both tokens have a price: half a value would read as the whole position.
    func fiatValue(in currency: Currency) -> Decimal? {
        guard let basePrice = Self.price(of: baseAsset, in: currency),
              let targetPrice = Self.price(of: targetAsset, in: currency) else {
            return nil
        }
        return baseAmount * basePrice + targetAmount * targetPrice
    }

    private static func price(of chainAsset: ChainAsset, in currency: Currency) -> Decimal? {
        chainAsset.asset.getPrice(for: currency).flatMap {
            Decimal(string: $0.price, locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    static func == (lhs: DeFiLiquidityPosition, rhs: DeFiLiquidityPosition) -> Bool {
        lhs.pool.poolId == rhs.pool.poolId &&
            lhs.pool.accountId == rhs.pool.accountId &&
            lhs.pool.reservesId == rhs.pool.reservesId &&
            lhs.baseAsset == rhs.baseAsset &&
            lhs.targetAsset == rhs.targetAsset &&
            lhs.baseAmount == rhs.baseAmount &&
            lhs.targetAmount == rhs.targetAmount &&
            lhs.sharePercent == rhs.sharePercent
    }
}

struct DeFiLiquidityPositionViewModel: Equatable {
    let title: String
    let kind: String
    let value: String?
    let share: String
    let amounts: String
    let identity: String?
    let baseSymbol: String
    let targetSymbol: String
    let baseIcon: URL?
    let targetIcon: URL?

    init(position: DeFiLiquidityPosition, currency: Currency, locale: Locale) {
        title = Self.pairTitle(position)
        kind = NSLocalizedString("earn.pool.kind", value: "Liquidity pool", comment: "")
        value = position.fiatValue(in: currency).map {
            DeFiAmountFormatting.fiat($0, currency: currency, locale: locale)
        }
        share = String(
            format: NSLocalizedString("earn.pool.share", value: "%@ of pool", comment: "Share of a liquidity pool"),
            DeFiAmountFormatting.percent(position.sharePercent, locale: locale)
        )
        amounts = Self.amounts(of: position, locale: locale)
        identity = position.ambiguousAssetIds.isEmpty ? nil : String(
            format: NSLocalizedString("earn.pool.token_id", value: "Token ID %@", comment: ""),
            position.ambiguousAssetIds.map(Self.shortAssetId).joined(separator: " / ")
        )
        baseSymbol = position.baseAsset.asset.symbolUppercased
        targetSymbol = position.targetAsset.asset.symbolUppercased
        baseIcon = position.baseAsset.asset.icon
        targetIcon = position.targetAsset.asset.icon
    }

    var accessibilityLabel: String {
        [title, kind, value, amounts, share, identity].compactMap { $0 }.joined(separator: ", ")
    }

    static func pairTitle(_ position: DeFiLiquidityPosition) -> String {
        "\(position.baseAsset.asset.symbolUppercased) / \(position.targetAsset.asset.symbolUppercased)"
    }

    static func amounts(of position: DeFiLiquidityPosition, locale: Locale) -> String {
        guard !position.isDust else {
            return String(
                format: NSLocalizedString(
                    "earn.pool.dust",
                    value: "Less than %@ of each token",
                    comment: "A pool position too small to show as amounts"
                ),
                DeFiAmountFormatting.amount(DeFiAmountFormatting.smallestAmount, locale: locale)
            )
        }
        return [(position.baseAmount, position.baseAsset), (position.targetAmount, position.targetAsset)]
            .map { "\(DeFiAmountFormatting.amount($0, locale: locale)) \($1.asset.symbolUppercased)" }
            .joined(separator: " + ")
    }

    private static func shortAssetId(_ assetId: String) -> String {
        guard assetId.count > 18 else { return assetId }
        return "\(assetId.prefix(10))…\(assetId.suffix(6))"
    }
}
