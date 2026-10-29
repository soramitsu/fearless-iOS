import Foundation
import SoraFoundation
import SSFModels

/// Readable wallet summaries, separate from token quantities, prices and input precision.
final class WalletFiatFormatter: LocalizableDecimalFormatting {
    let currency: Currency
    var locale: Locale!

    init(currency: Currency, locale: Locale) {
        self.currency = currency
        self.locale = locale
    }

    func stringFromDecimal(_ value: Decimal) -> String? {
        guard !value.isNaN else { return nil }
        let formatter = numberFormatter()
        if #available(iOS 18.0, *), abs(value) >= 1_000_000 {
            return Decimal.FormatStyle.Currency(code: currency.id.uppercased(), locale: locale)
                .rounded(rule: .towardZero)
                .precision(.fractionLength(0 ... formatter.maximumFractionDigits))
                .notation(.compactName)
                .format(value)
        }
        return fullStringFromDecimal(value)
    }

    /// VoiceOver can read the unabridged amount even when the visual summary is compact.
    func fullStringFromDecimal(_ value: Decimal) -> String? {
        guard !value.isNaN else { return nil }
        let formatter = numberFormatter()
        let minimum = Decimal(sign: .plus, exponent: -formatter.maximumFractionDigits, significand: 1)
        if value != 0, abs(value) < minimum {
            let threshold = value < 0 ? -minimum : minimum
            return formatter.string(from: NSDecimalNumber(decimal: threshold)).map {
                (value < 0 ? ">\u{00a0}" : "<\u{00a0}") + $0
            }
        }
        return formatter.string(from: NSDecimalNumber(decimal: value))
    }

    private func numberFormatter() -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currency.id.uppercased()
        formatter.currencySymbol = currency.symbol
        formatter.minimumFractionDigits = 0
        formatter.roundingMode = .down
        formatter.usesSignificantDigits = false
        return formatter
    }
}
