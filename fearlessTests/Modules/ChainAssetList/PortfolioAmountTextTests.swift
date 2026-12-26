import XCTest

@testable import fearless

/// The Wallet tab never shows more of a coin than is held, and never "0" for a balance above zero.
final class PortfolioAmountTextTests: XCTestCase {
    private static let posix = Locale(identifier: "en_US_POSIX")
    private let english = Locale(identifier: "en_US")
    private let japanese = Locale(identifier: "ja_JP")
    /// The languages the app ships.
    private let shipped = ["en", "id", "ja", "pt-PT", "pt", "ru", "tr", "vi", "zh-Hans"].map(Locale.init(identifier:))

    private func row(_ amount: String, _ locale: Locale) -> String {
        PortfolioAmountText.row(Self.decimal(amount), locale: locale)
    }

    private static func decimal(_ text: String) -> Decimal {
        Decimal(string: text, locale: posix) ?? .nan
    }

    // MARK: - A row's amount

    func testRowAmountsInEnglishAndJapaneseNumberFormats() {
        let expected = [
            ("0", "0"),
            ("0.00053633", "0.00053633"),
            ("0.0004", "0.0004"),
            ("0.9996", "0.9996"),
            ("1", "1.000"),
            ("1234.5678", "1234.567"),
            // 18 decimals: the smallest unit of ETH, a typical ETH balance, and one just under and over 1.
            ("0.000000000000000001", "<0.00000001"),
            ("0.123456789012345678", "0.12345678"),
            ("0.999999999999999999", "0.99999999"),
            ("1.999999999999999999", "1.999"),
            ("12345678901234567890.123456789012345678", "12345678901234567890.123")
        ]

        for locale in [english, japanese, Locale(identifier: "en"), Locale(identifier: "ja")] {
            for (amount, text) in expected {
                XCTAssertEqual(row(amount, locale), text, "\(amount) in \(locale.identifier)")
            }
        }
    }

    func testAmountsUnderOneKeepEightDecimalsAndAtLeastThree() {
        XCTAssertEqual(row("0.5", english), "0.500", "As before")
        XCTAssertEqual(row("0.25", english), "0.250")
        XCTAssertEqual(row("0.009", english), "0.009")
        XCTAssertEqual(row("0.0009999", english), "0.0009999")
        XCTAssertEqual(row("0.123456789", english), "0.12345678", "The ninth decimal is dropped, not rounded")
        XCTAssertEqual(row("0.00000001", english), "0.00000001")
        XCTAssertEqual(row("0.000000019", english), "0.00000001")
        XCTAssertEqual(row("0.000000009999", english), "<0.00000001", "A little is not nothing")
    }

    func testAmountsFromOneUpKeepThreeDecimalsRoundedDown() {
        XCTAssertEqual(row("1.0009", english), "1.000")
        XCTAssertEqual(row("7", english), "7.000")
        XCTAssertEqual(row("999999.9999", english), "999999.999", "Not 1000000.000")
        XCTAssertEqual(row("1000", english), "1000.000", "No grouping, as before")
    }

    func testAmountsUseTheDecimalSeparatorOfTheLanguage() {
        let russian = Locale(identifier: "ru_RU")
        XCTAssertEqual(row("0", russian), "0")
        XCTAssertEqual(row("0.00053633", russian), "0,00053633")
        XCTAssertEqual(row("1", russian), "1,000")
        XCTAssertEqual(row("1234.5678", russian), "1234,567")
        XCTAssertEqual(row("0.000000000000000001", russian), "<0,00000001")
        XCTAssertEqual(PortfolioAmountText.exact(Self.decimal("1234.5678"), locale: russian), "1234,5678")
    }

    /// What three decimals already showed in full reads as it did, in every shipped language and in
    /// languages that write their own digits.
    func testAmountsThatFitThreeDecimalsReadAsBefore() {
        let amounts = ["0.001", "0.123", "0.25", "0.5", "1", "7", "12.34", "50", "1000", "1234.567", "999999.999"]
        let ownDigits = ["ar_EG", "fa_IR", "hi_IN", "bn_BD", "de_CH"].map(Locale.init(identifier:))

        for locale in shipped + ownDigits {
            for amount in amounts {
                let before = Self.decimal(amount).toString(locale: locale, minimumDigits: 3, maximumDigits: 3)
                XCTAssertEqual(row(amount, locale), before, "\(amount) in \(locale.identifier)")
            }
            XCTAssertEqual(row("0", locale), Decimal.zero.toString(locale: locale, minimumDigits: 0, maximumDigits: 0))
        }
    }

    /// Amounts of every size and precision: what a row shows is above zero, not more than the
    /// amount, and less than one unit of its last decimal below it.
    func testARowNeverShowsMoreThanIsHeldNorZeroForABalance() throws {
        let smallest = Self.decimal("0.00000001")
        var state: UInt64 = 0x2026_1225
        func digits(_ count: Int) -> String {
            (0 ..< count).map { _ -> String in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return String((state >> 33) % 10)
            }.joined()
        }

        var checked = 0
        for wholeDigits in 0 ... 20 {
            for decimals in [0, 3, 6, 8, 9, 12, 18] {
                for _ in 0 ..< 6 {
                    let whole = wholeDigits == 0 ? "0" : String((state >> 7) % 9 + 1) + digits(wholeDigits - 1)
                    let amount = Self.decimal(decimals == 0 ? whole : whole + "." + digits(decimals))
                    guard amount > .zero else { continue }
                    let text = PortfolioAmountText.row(amount, locale: english)

                    if text.hasPrefix("<") {
                        XCTAssertEqual(text, "<0.00000001")
                        XCTAssertLessThan(amount, smallest, "\(amount)")
                    } else {
                        let shown = try XCTUnwrap(Decimal(string: text, locale: Self.posix), text)
                        XCTAssertGreaterThan(shown, .zero, "\(amount) reads \(text)")
                        XCTAssertLessThanOrEqual(shown, amount, "\(amount) reads \(text)")
                        XCTAssertLessThan(amount - shown, amount < 1 ? smallest : Self.decimal("0.001"), "\(amount) reads \(text)")
                    }
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 800)
    }

    // MARK: - The row that adds up a token over its networks

    func testTheSumOfATokenKeepsEveryDigit() {
        let amounts = [
            "0", "5", "0.5", "1234.5678", "0.00053633", "0.000000000000000001", "0.123456789012345678",
            // NumberFormatter reads these as 1234567.12345679 and 36028797018964000.
            "1234567.123456789012345678", "36028797018963968.000000000000000001"
        ]
        for locale in [english, japanese] {
            for amount in amounts {
                XCTAssertEqual(PortfolioAmountText.exact(Self.decimal(amount), locale: locale), amount)
            }
        }
    }

    func testOrdinarySumsReadAsBefore() {
        for locale in shipped {
            for amount in ["0", "5", "0.5", "12.34", "1234.5678", "0.00053633", "1000000"] {
                let before = Self.decimal(amount).toString(locale: locale, minimumDigits: 0, maximumDigits: 18)
                XCTAssertEqual(PortfolioAmountText.exact(Self.decimal(amount), locale: locale), before, "\(amount) in \(locale.identifier)")
            }
        }
    }
}
