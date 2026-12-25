import Foundation

/// How the Wallet tab writes a coin amount.
///
/// Always rounded down, so a row never shows more than is held, and a balance above zero never reads as zero:
/// - zero reads "0";
/// - from 1 up, three decimals, as the rows have always shown;
/// - under 1, up to eight decimals and at least three, the digits the Send screen shows;
/// - under 0.00000001, "<0.00000001".
///
/// The digits are taken from the decimal itself. `NumberFormatter` reads an amount as a `Double`, which keeps
/// about 15 digits and rounds the rest to the nearest.
enum PortfolioAmountText {
    /// The decimals of an amount of 1 or more, and the fewest of a smaller one.
    static let decimals = 3
    /// The most decimals of an amount under 1.
    static let smallAmountDecimals = 8

    /// The amount of one asset on one network.
    static func row(_ amount: Decimal, locale: Locale) -> String {
        guard amount > .zero else {
            return write(.zero, minimumDecimals: 0, locale: locale)
        }

        let smallest = Decimal(sign: .plus, exponent: -smallAmountDecimals, significand: 1)
        guard amount >= smallest else {
            return "<" + write(smallest, minimumDecimals: 0, locale: locale)
        }

        let shown = roundedDown(amount, decimals: amount < 1 ? smallAmountDecimals : decimals)
        return write(shown, minimumDecimals: decimals, locale: locale)
    }

    /// Every digit of the amount, for the row that adds up one token over several networks.
    static func exact(_ amount: Decimal, locale: Locale) -> String {
        write(amount > .zero ? amount : .zero, minimumDecimals: 0, locale: locale)
    }

    private static func roundedDown(_ amount: Decimal, decimals: Int) -> Decimal {
        var value = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, decimals, .down)
        return rounded
    }

    /// The digits of `amount` with the decimal separator and the digits of `locale`, and no grouping.
    private static func write(_ amount: Decimal, minimumDecimals: Int, locale: Locale) -> String {
        var value = amount
        let parts = NSDecimalString(&value, [NSLocale.Key.decimalSeparator: "."])
            .split(separator: ".", omittingEmptySubsequences: false)
        let whole = parts.first.map(String.init) ?? "0"
        var fraction = parts.count > 1 ? String(parts[1]) : ""
        while fraction.count > minimumDecimals, fraction.hasSuffix("0") {
            fraction.removeLast()
        }
        fraction += String(repeating: "0", count: max(0, minimumDecimals - fraction.count))

        let symbols = NumberFormatter()
        symbols.locale = locale
        let separator = symbols.decimalSeparator ?? "."
        // Only a language that writes its own digits needs each one looked up.
        let ownDigits = symbols.string(from: 0) == "0" ? nil : (0 ... 9).map {
            symbols.string(from: NSNumber(value: $0)) ?? String($0)
        }

        return (fraction.isEmpty ? whole : whole + "." + fraction).map { character -> String in
            if character == "." {
                return separator
            }
            guard let ownDigits, let digit = character.wholeNumberValue, ownDigits.indices.contains(digit) else {
                return String(character)
            }
            return ownDigits[digit]
        }.joined()
    }
}
