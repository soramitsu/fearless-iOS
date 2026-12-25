import BigInt
import SnapKit
import SoraFoundation
import SSFModels
import UIKit
import XCTest

@testable import fearless

/// The rows the Wallet tab builds for small balances.
final class PortfolioSmallAmountRowTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    /// 536,330 lamports, the balance that read "0.001".
    func testASmallSolBalanceReadsInFullWithItsValue() throws {
        let sol = Self.chainAsset("SOL", precision: 9, price: "56.12")
        let list = Self.list([sol: (536_330, 0)], locale: english)

        let row = try XCTUnwrap(list.networkSections.flatMap(\.rows).first)
        XCTAssertEqual(row.balanceString, .normal("0.00053633"))
        XCTAssertNil(row.transferableString)
        // 0.00053633 × 56.12 = 0.0300988396: the value keeps six digits, so it is not "$0" either.
        XCTAssertEqual(row.totalAmountString, .normal("$0.0300988"))
        XCTAssertEqual(list.networkSections.first?.fiatSubtotal, "$0.0300988")
        XCTAssertEqual(list.tokenRows.first?.amountText, "0.00053633 SOL")
        XCTAssertEqual(list.tokenRows.first?.fiatText, "$0.0300988")

        let japanese = try XCTUnwrap(
            Self.list([sol: (536_330, 0)], locale: Locale(identifier: "ja_JP")).networkSections.flatMap(\.rows).first
        )
        XCTAssertEqual(japanese.balanceString, .normal("0.00053633"))
    }

    func testABalanceUnderHalfAThousandthIsNotZero() throws {
        let sol = Self.chainAsset("SOL", precision: 9)
        let row = try XCTUnwrap(Self.list([sol: (400_000, 0)], locale: english).networkSections.flatMap(\.rows).first)

        XCTAssertEqual(row.balanceString, .normal("0.0004"))
    }

    func testTheSmallestUnitOfAnEighteenDecimalCoinIsNotZero() throws {
        let coin = Self.chainAsset("WEI", precision: 18)
        let list = Self.list([coin: (1, 0)], locale: english)

        let row = try XCTUnwrap(list.networkSections.flatMap(\.rows).first)
        XCTAssertEqual(row.balanceString, .normal("<0.00000001"))
        XCTAssertEqual(list.tokenRows.first?.amountText, "0.000000000000000001 WEI")
    }

    func testAnAmountJustUnderOneIsNotRoundedUp() throws {
        let sol = Self.chainAsset("SOL", precision: 9)
        let rows = Self.list([sol: (999_600_000, 0)], locale: english).networkSections.flatMap(\.rows)

        XCTAssertEqual(rows.first?.balanceString, .normal("0.9996"))
    }

    /// The wallet of the pictures, row by row: real networks, and a network without a balance.
    func testEveryRowOfAWalletWithSmallBalances() throws {
        defer { ExactAssetPriceCache.shared.clear() }
        let holdings = try PortfolioSmallAmountFixture.holdings()
        let list = PortfolioSmallAmountFixture.list(
            wallet: holdings.wallet, balances: holdings.balances, locale: english, lens: .token
        )
        func row(_ symbol: String, on network: String) -> ChainAccountBalanceCellViewModel? {
            list.tokenChildCells.values.first {
                $0.chainAsset.chain.name == network && $0.chainAsset.asset.symbol.uppercased() == symbol
            }
        }

        XCTAssertEqual(row("SOL", on: "Solana")?.balanceString, .normal("0.00053633"))
        XCTAssertEqual(row("DOT", on: "Polkadot")?.balanceString, .normal("0.00100842"))
        XCTAssertEqual(row("DOT", on: "Polkadot AssetHub")?.balanceString, .normal("0.0008"))
        XCTAssertEqual(row("DOT", on: "Polkadot People")?.balanceString, .normal("0"))
        XCTAssertEqual(row("KSM", on: "Kusama")?.balanceString, .normal("1234.567"))
        XCTAssertEqual(row("ETH", on: "Ethereum")?.balanceString, .normal("<0.00000001"))
        XCTAssertEqual(
            list.tokenRows.first { $0.model.symbol.uppercased() == "DOT" }?.amountText.uppercased(),
            "0.0018084223 DOT"
        )
        // 0.00053633 SOL at $141.02 is $0.0756332566: six digits to the nearest.
        XCTAssertEqual(row("SOL", on: "Solana")?.totalAmountString, .normal("$0.0756333"))
    }

    func testTheTransferablePartOfASmallBalanceIsWrittenTheSameWay() throws {
        let sol = Self.chainAsset("SOL", precision: 9)
        let row = try XCTUnwrap(Self.list([sol: (536_330, 500_000)], locale: english).networkSections.flatMap(\.rows).first)

        XCTAssertEqual(row.balanceString, .normal("0.00053633"))
        XCTAssertEqual(row.transferableString, PortfolioTestCopy.text("portfolio.asset.transferable", "0.00003633"))
    }

    /// The value beside the amount: six digits to the nearest, so a small value is never "$0".
    func testTheValueBesideASmallAmountIsNotZero() throws {
        let formatter = AssetBalanceFormatterFactory()
            .createTokenFormatter(for: AssetBalanceDisplayInfo.forCurrency(Currency.defaultCurrency()), usageCase: .fiat)
            .value(for: english)

        for value in ["0.0300988396", "0.004", "0.00000123456789", "0.000000000000000001"] {
            let text = try XCTUnwrap(formatter.stringFromDecimal(try XCTUnwrap(Decimal(string: value))), value)
            let shown = try XCTUnwrap(Decimal(string: text.replacingOccurrences(of: "$", with: "")), text)
            XCTAssertGreaterThan(shown, .zero, "\(value) reads \(text)")
        }
    }
}

/// Where the row puts a coin's symbol and its amount, now that the amount takes the room the symbol leaves.
/// A table sizes each row, as the list does.
final class PortfolioAmountRowLayoutTests: XCTestCase {
    fileprivate typealias Fixture = (symbol: String, precision: UInt16, units: UInt64, amount: String)

    private let english = Locale(identifier: "en_US")

    /// The longest amounts the rule writes, in a row under a token on the narrowest screen there is, 320 points.
    /// The row's cell is used again for the next amount. UIStackView kept the amount to half of the row, so
    /// "0.00053633" broke after its ninth character with room beside it.
    func testTheLongestAmountsStayOnOneLineOfANarrowNestedRow() throws {
        let (window, table) = try host(width: 320)
        defer { CovDFixtures.tearDown(window) }
        let fixtures: [(UInt16, UInt64, String)] = [
            (9, 536_330, "0.00053633"), (18, 1, "<0.00000001"), (9, 123_456_789, "0.12345678"),
            (9, 123_456_789_000_000, "123456.789"), (9, 2_500_000_000, "2.500")
        ]

        for (precision, units, amount) in fixtures {
            let model = try PortfolioSmallAmountFixture.row("SOL", precision: precision, units: units, locale: english)
            XCTAssertEqual(model.balanceString, .normal(amount))

            let cell = try XCTUnwrap(table.show([model], nested: true).first, amount)
            let label = try XCTUnwrap(PortfolioSmallAmountFixture.labels(in: cell).first { $0.text == amount }, amount)
            XCTAssertEqual(cell.contentView.bounds.width, 320, accuracy: 0.5)
            XCTAssertGreaterThan(label.bounds.width, 0)
            XCTAssertEqual(PortfolioSmallAmountFixture.lines(of: label), 1, "\(amount) is broken over two lines")
            XCTAssertGreaterThanOrEqual(
                label.bounds.width + 0.5, PortfolioSmallAmountFixture.width(ofTextIn: label), "\(amount) is cut"
            )
        }
    }

    /// Exercise the device's own window and horizontal safe area as well as the fixed usable widths.
    func testSmallAmountFitsOnOneLineWithTheScenesActualInsets() throws {
        let (window, table) = try host(width: 320)
        defer { CovDFixtures.tearDown(window) }
        let scene = try XCTUnwrap(window.windowScene)
        if #available(iOS 26.0, *) {
            window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        } else {
            window.frame = scene.coordinateSpace.bounds
        }
        window.layoutIfNeeded()
        table.view.frame = try XCTUnwrap(window.rootViewController).view.bounds
        table.view.insetsContentViewsToSafeArea = true
        let model = try PortfolioSmallAmountFixture.row("SOL", precision: 9, units: 536_330, locale: english)
        let cell = try XCTUnwrap(table.show([model], nested: true).first)
        let amount = try XCTUnwrap(PortfolioSmallAmountFixture.labels(in: cell).first { $0.text == "0.00053633" })
        XCTAssertGreaterThanOrEqual(cell.contentView.bounds.width, 320)
        XCTAssertEqual(PortfolioSmallAmountFixture.lines(of: amount), 1)
        XCTAssertGreaterThanOrEqual(amount.bounds.width + 0.5, PortfolioSmallAmountFixture.width(ofTextIn: amount))
        let frame = amount.convert(amount.bounds, to: window)
        XCTAssertGreaterThanOrEqual(frame.minX, window.safeAreaInsets.left)
        XCTAssertLessThanOrEqual(frame.maxX, window.bounds.width - window.safeAreaInsets.right)
    }

    /// A long symbol with a long amount on a 320-point screen: in a row of the list and in a row under a
    /// token, at the usual and at the largest text size. Side by side, the symbol keeps what it had
    /// before, its own width or its half of the row, and the amount takes the rest and wraps in it. Stacked, at
    /// the largest size, the amount lies under the symbol. Nothing is cut, and nothing leaves the card.
    func testALongSymbolAndALongAmountShareANarrowRowAtBothTextSizes() throws {
        let fixtures: [Fixture] = [
            ("XSTUSD", 18, 1, "<0.00000001"), ("XSTUSD", 9, 123_456_789_123_000_000, "123456789.123"),
            ("LONGSYMBOLTOKEN", 18, 1, "<0.00000001"), ("LONGSYMBOLTOKEN", 9, 123_456_789_123_000_000, "123456789.123")
        ]
        let models = try rows(fixtures)

        for largestText in [false, true] {
            for nested in [false, true] {
                let name = "long-symbol-\(nested ? "nested-row" : "row")-\(largestText ? "largest-text" : "usual-text")-320"
                let (window, table) = try host(width: 320, largestText: largestText)
                defer { CovDFixtures.tearDown(window) }
                let cells = table.show(models, nested: nested)

                for (cell, fixture) in zip(cells, fixtures) {
                    let what = "\(name): \(fixture.symbol) \(fixture.amount)"
                    let labels = PortfolioSmallAmountFixture.labels(in: cell.cloudView)
                        .filter { PortfolioSmallAmountFixture.isShown($0) && $0.text?.isEmpty == false }
                    let symbol = try XCTUnwrap(labels.first { $0.text == fixture.symbol }, what)
                    let amount = try XCTUnwrap(labels.first { $0.text == fixture.amount }, what)
                    let row = try XCTUnwrap(symbol.superview, what)
                    XCTAssertTrue(amount.superview === row, what)

                    if largestText {
                        XCTAssertGreaterThanOrEqual(amount.frame.minY + 0.5, symbol.frame.maxY, "\(what): not stacked")
                    } else {
                        assertSideBySide(symbol: symbol, amount: amount, in: row, what)
                    }
                    for label in labels {
                        let text = label.text ?? ""
                        let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                        XCTAssertGreaterThanOrEqual(label.bounds.height + 1, needed.height, "\(what): \(text) is cut")
                        let frame = label.convert(label.bounds, to: cell.cloudView)
                        XCTAssertTrue(
                            cell.cloudView.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                            "\(what): \(text) at \(frame) leaves the card \(cell.cloudView.bounds)"
                        )
                    }
                }
                let height = min(window.bounds.height, table.view.contentSize.height + 16)
                add(PortfolioSmallAmountFixture.picture(of: window, height: height, name: "wallet-small-amounts-\(name)"))
            }
        }
    }

    /// The amount now claims its width more strongly than it did. A row whose amount fitted in its half of the
    /// row must come out exactly as before: every label where it was, and the row as tall. Each row is laid out
    /// as it is now, and then again with the claim on width it had before.
    func testRowsThatFittedBeforeAreLaidOutAsBefore() throws {
        let fixtures: [Fixture] = [
            ("DOT", 10, 123_450_000_000, "12.345"), ("KSM", 12, 1_234_567_800_000_000, "1234.567"),
            ("SOL", 9, 500_000_000, "0.500"), ("USDT", 6, 100_250_000, "100.250"),
            ("ETH", 18, 2_000_000_000_000_000_000, "2.000"), ("DOT", 10, 8_000_000, "0.0008")
        ]
        let models = try rows(fixtures)

        for width: CGFloat in [320, 375, 402] {
            for largestText in [false, true] {
                for nested in [false, true] {
                    let name = "\(Int(width)) points, \(largestText ? "largest" : "usual") text, "
                        + (nested ? "nested row" : "row")
                    let (window, table) = try host(width: width, largestText: largestText)
                    defer { CovDFixtures.tearDown(window) }
                    XCTAssertEqual(table.show(models, nested: nested).count, fixtures.count, name)

                    let now = table.layout()
                    XCTAssertEqual(table.claimWidthAsBeforeTheFix(), fixtures.count, name)
                    assertSame(now, table.layout(), name)
                }
            }
        }
    }

    /// The check above is worth something only if the old claim is put back faithfully. With it, on a 320-point
    /// screen, "0.00053633" breaks in two again, as the build before the fix drew it, and the row grows.
    func testTheClaimFromBeforeTheFixBreaksASmallAmountOnANarrowScreen() throws {
        let (window, table) = try host(width: 320)
        defer { CovDFixtures.tearDown(window) }
        let model = try PortfolioSmallAmountFixture.row("SOL", precision: 9, units: 536_330, locale: english)

        for nested in [false, true] {
            let what = nested ? "nested row" : "row"
            let cell = try XCTUnwrap(table.show([model], nested: nested).first, what)
            let amount = try XCTUnwrap(PortfolioSmallAmountFixture.labels(in: cell).first { $0.text == "0.00053633" }, what)
            let row = try XCTUnwrap(amount.superview, what)
            XCTAssertEqual(PortfolioSmallAmountFixture.lines(of: amount), 1, what)
            let height = cell.frame.height

            XCTAssertEqual(table.claimWidthAsBeforeTheFix(), 1, what)
            XCTAssertEqual(PortfolioSmallAmountFixture.lines(of: amount), 2, "\(what): the old claim keeps the amount whole")
            XCTAssertLessThanOrEqual(amount.frame.width, row.bounds.width / 2, what)
            XCTAssertGreaterThan(cell.frame.height, height, "\(what): the broken amount did not make the row taller")
        }
    }
}

private extension PortfolioAmountRowLayoutTests {
    /// A dark window of this width and text size with a table that sizes its rows. It is tall enough to show
    /// every row of a test at once.
    func host(width: CGFloat, largestText: Bool = false) throws -> (UIWindow, SmallAmountTable) {
        let controller = UIViewController()
        let window = try CovDFixtures.host(controller, size: CGSize(width: width, height: largestText ? 4000 : 1000))
        window.overrideUserInterfaceStyle = .dark
        if #available(iOS 17.0, *) {
            window.traitOverrides.preferredContentSizeCategory = largestText ? .accessibilityExtraExtraExtraLarge : .large
        }
        controller.view.backgroundColor = UIColor(named: "fwBgBase")
        let table = SmallAmountTable()
        // The fixture specifies the usable width. A Duo scene can inset the right edge of a
        // synthetic 320-point window a second time, leaving only 252 points for the cell.
        table.view.insetsContentViewsToSafeArea = false
        table.view.frame = controller.view.bounds
        controller.view.addSubview(table.view)
        window.layoutIfNeeded()
        return (window, table)
    }

    func rows(_ fixtures: [Fixture]) throws -> [ChainAccountBalanceCellViewModel] {
        let models = try fixtures.map {
            try PortfolioSmallAmountFixture.row($0.symbol, precision: $0.precision, units: $0.units, locale: english)
        }
        XCTAssertEqual(models.map(\.balanceString), fixtures.map { .normal($0.amount) })
        return models
    }

    /// The symbol has its own width, or its half of the row when it is longer. The amount has its own width, or
    /// what the symbol leaves when it is longer. There is the row's space between them.
    func assertSideBySide(symbol: UILabel, amount: UILabel, in row: UIView, _ what: String) {
        let half = row.bounds.width / 2 - 4
        let symbolWidth = PortfolioSmallAmountFixture.width(ofTextIn: symbol)
        if symbolWidth <= half {
            XCTAssertEqual(symbol.frame.width, symbolWidth, accuracy: 1, "\(what): the symbol's width")
            XCTAssertEqual(PortfolioSmallAmountFixture.lines(of: symbol), 1, "\(what): the symbol is broken")
        } else {
            XCTAssertLessThanOrEqual(symbol.frame.width, half + 0.5, "\(what): the symbol takes more than its half")
            XCTAssertGreaterThan(symbol.frame.width, half * 0.7, "\(what): the symbol is squeezed out")
        }
        let rest = row.bounds.width - symbol.frame.width - 8
        let amountWidth = PortfolioSmallAmountFixture.width(ofTextIn: amount)
        if amountWidth <= rest {
            XCTAssertEqual(amount.frame.width, amountWidth, accuracy: 1, "\(what): the amount's width")
            XCTAssertEqual(PortfolioSmallAmountFixture.lines(of: amount), 1, "\(what): the amount is broken with room for it")
        } else {
            XCTAssertLessThanOrEqual(amount.frame.width, rest + 0.5, "\(what): the amount takes more than is left")
            XCTAssertGreaterThan(amount.frame.width, rest * 0.7, "\(what): the amount does not use what is left")
        }
        XCTAssertGreaterThanOrEqual(amount.frame.minX + 0.5, symbol.frame.maxX + 8, "\(what): the amount lies over the symbol")
        XCTAssertLessThanOrEqual(amount.frame.maxX, row.bounds.width + 0.5, "\(what): the amount leaves the row")
    }

    func assertSame(_ now: [SmallAmountTable.Row], _ before: [SmallAmountTable.Row], _ name: String) {
        XCTAssertEqual(now.count, before.count, name)
        for (index, rows) in zip(now, before).enumerated() {
            XCTAssertTrue(same(rows.0.frame, rows.1.frame), "\(name), row \(index): \(rows.0.frame) was \(rows.1.frame)")
            XCTAssertEqual(rows.0.labels.map(\.text), rows.1.labels.map(\.text), "\(name), row \(index)")
            for (label, old) in zip(rows.0.labels, rows.1.labels) {
                XCTAssertTrue(
                    same(label.frame, old.frame), "\(name), row \(index): \(label.text) at \(label.frame) was at \(old.frame)"
                )
            }
        }
    }

    func same(_ one: CGRect, _ other: CGRect) -> Bool {
        abs(one.minX - other.minX) < 0.01 && abs(one.minY - other.minY) < 0.01
            && abs(one.width - other.width) < 0.01 && abs(one.height - other.height) < 0.01
    }
}

/// A table that sizes rows of the Wallet tab itself, as the list does, and uses their cells again.
private final class SmallAmountTable: NSObject, UITableViewDataSource {
    struct Row {
        let frame: CGRect
        let labels: [(text: String, frame: CGRect)]
    }

    let view = UITableView(frame: .zero, style: .plain)
    private var rows: [ChainAccountBalanceCellViewModel] = []
    private var nested = false

    override init() {
        super.init()
        view.register(ChainAccountBalanceTableCell.self, forCellReuseIdentifier: "row")
        view.rowHeight = UITableView.automaticDimension
        view.estimatedRowHeight = ChainAccountBalanceTableCell.LayoutConstants.cellHeight
        view.separatorStyle = .none
        view.backgroundColor = .clear
        view.contentInsetAdjustmentBehavior = .never
        view.dataSource = self
    }

    /// Shows these rows, as rows of the list or as rows under a token, and returns their cells.
    func show(_ rows: [ChainAccountBalanceCellViewModel], nested: Bool) -> [ChainAccountBalanceTableCell] {
        self.rows = rows
        self.nested = nested
        view.reloadData()
        view.layoutIfNeeded()
        let cells = cells()
        XCTAssertEqual(cells.count, rows.count, "not every row is on the screen")
        return cells
    }

    /// Where every row lies in the table, and every label that is shown on its card. The Send and Receive
    /// buttons behind the card are left out: a cell puts them in only at its second layout.
    func layout() -> [Row] {
        cells().map { cell in
            Row(
                frame: cell.frame,
                labels: PortfolioSmallAmountFixture.labels(in: cell.cloudView)
                    .filter { PortfolioSmallAmountFixture.isShown($0) && $0.text?.isEmpty == false }
                    .map { (text: $0.text ?? "", frame: $0.convert($0.bounds, to: cell)) }
            )
        }
    }

    /// Gives the symbol and the amount of every row the claim on their width they had before the fix: the
    /// default 750 for both, which is under UIStackView's half-row limits of 950 and 951, and no limit of the
    /// cell's own on the symbol. The table then sizes the rows again. Returns how many rows it changed.
    func claimWidthAsBeforeTheFix() -> Int {
        var changed = 0
        for cell in cells() {
            let claims = PortfolioSmallAmountFixture.labels(in: cell).filter {
                $0.contentCompressionResistancePriority(for: .horizontal).rawValue > 951
            }
            guard claims.count == 2, let row = claims[0].superview, claims[1].superview === row else { continue }
            for limit in row.constraints where limit.firstAttribute == .width && limit.relation == .lessThanOrEqual
                && limit.priority.rawValue == 999 && claims.contains(where: { $0 === limit.firstItem }) {
                limit.isActive = false
            }
            for label in claims {
                label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
                // A label keeps the width it was last wrapped to until it is told to work it out again.
                label.preferredMaxLayoutWidth = 0
                label.invalidateIntrinsicContentSize()
            }
            cell.setNeedsLayout()
            changed += 1
        }
        UIView.performWithoutAnimation {
            view.beginUpdates()
            view.endUpdates()
            view.layoutIfNeeded()
        }
        return changed
    }

    func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int { rows.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        (cell as? ChainAccountBalanceTableCell)?.bind(to: rows[indexPath.row], showsNetwork: true, indented: nested)
        return cell
    }

    private func cells() -> [ChainAccountBalanceTableCell] {
        view.visibleCells.compactMap { $0 as? ChainAccountBalanceTableCell }.sorted { $0.frame.minY < $1.frame.minY }
    }
}

private extension PortfolioSmallAmountRowTests {
    static func chainAsset(_ symbol: String, precision: UInt16, price: String? = nil) -> ChainAsset {
        PortfolioSmallAmountFixture.coin(symbol, precision: precision, price: price)
    }

    /// The Wallet tab's list for one wallet. `balances` are (free, frozen) in the coin's smallest unit.
    static func list(_ balances: [ChainAsset: (UInt64, UInt64)], locale: Locale) -> ChainAssetListViewModel {
        PortfolioSmallAmountFixture.list(
            wallet: AccountGenerator.generateMetaAccount(),
            balances: balances.map { ($0.key, $0.value.0, $0.value.1) },
            locale: locale,
            lens: .token
        )
    }
}

/// The Wallet tab's list with small balances as the app draws it: the rows of the real factory in the real list,
/// in English and Japanese, at the usual and at the largest text size. Icons are left out, so nothing is fetched.
@MainActor
final class PortfolioSmallAmountPictureTests: XCTestCase {
    private static let phone = CGSize(width: 402, height: 874)
    private static let smallestPhone = CGSize(width: 320, height: 568)

    func testSmallBalancesAreDrawnWholeInEnglishAndJapaneseAtBothTextSizes() async throws {
        defer { ExactAssetPriceCache.shared.clear() }
        for language in ["en", "ja"] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                for lens in PortfolioLens.allCases {
                    try await draw(language: language, category: category, lens: lens, size: Self.phone)
                }
            }
        }
    }

    func testSmallBalancesAreDrawnWholeOnTheSmallestPhone() async throws {
        defer { ExactAssetPriceCache.shared.clear() }
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            try await draw(language: "ja", category: category, lens: .token, size: Self.smallestPhone)
        }
    }

    // MARK: - One list, drawn page by page

    private func draw(language: String, category: UIContentSizeCategory, lens: PortfolioLens, size: CGSize) async throws {
        let holdings = try PortfolioSmallAmountFixture.holdings()
        let locale = Locale(identifier: language)
        let model = PortfolioSmallAmountFixture.withoutIcons(
            PortfolioSmallAmountFixture.list(wallet: holdings.wallet, balances: holdings.balances, locale: locale, lens: lens)
        )
        let walletId = try XCTUnwrap(model.walletId)
        let dot = try XCTUnwrap(model.tokenRows.first { $0.model.symbol.uppercased() == "DOT" })
        XCTAssertEqual(dot.amountText.uppercased(), "0.0018084223 DOT", "The sum of a token keeps every digit")
        XCTAssertEqual(dot.model.allChildren.count, 3, "Two networks with DOT and one without")

        let suite = "small-amount-pictures-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Open the DOT row and its networks without a balance, as a tap on each would.
        let store = PortfolioCollapseStore(userDefaults: defaults)
        store.setIdentifiers([dot.model.id], walletId: walletId, kind: "token")
        store.setIdentifiers([dot.model.id], walletId: walletId, kind: "token-zero")

        let controller = ChainAssetListViewController(
            bannersViewController: nil,
            output: SmallAmountListOutput(),
            keyboardAdoptable: false,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: language)),
            collapseStore: store
        )
        // A cold test host can take a while to connect its scene on a loaded machine.
        CovDFixtures.spin(timeout: 45) { UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene } }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .dark
        if #available(iOS 17.0, *) { window.traitOverrides.preferredContentSizeCategory = category }
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        // The list is a clear child of the Wallet tab, so it is drawn on the tab's own background.
        let parent = UIViewController()
        window.traitCollection.performAsCurrent {
            parent.view.backgroundColor = UIColor(named: "fwBgBase")
            parent.addChild(controller)
            parent.view.addSubview(controller.view)
            controller.view.snp.makeConstraints { $0.edges.equalToSuperview() }
            controller.didMove(toParent: parent)
            window.rootViewController = parent
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }
        controller.didReceive(viewModel: model)

        let table = controller.rootView.tableView
        let largeText = category.isAccessibilityCategory
        let name = "wallet-small-amounts-\(language)-\(largeText ? "largest-text" : "usual-text")-\(lens.rawValue)"
            + "-\(Int(size.width))"
        var seen = Set<String>()
        for page in 1 ... 16 {
            // The first rows of a list rise into place for less than half a second, or longer on a loaded machine.
            await settle(window, for: page == 1 ? 0.6 : 0.15)
            if page == 1 { await waitForRise(of: table, in: window, name) }
            for cell in table.visibleCells {
                // The card of a row; its swipe buttons lie outside it and are not drawn.
                let card = (cell as? SwipableTableViewCell)?.cloudView ?? cell.contentView
                for label in PortfolioSmallAmountFixture.labels(in: card) where isShown(label) {
                    guard let text = label.text, !text.isEmpty else { continue }
                    seen.insert(text)
                    XCTAssertGreaterThan(label.bounds.width, 0, "\(name): \(text)")
                    let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                    XCTAssertGreaterThanOrEqual(label.bounds.height + 1, needed.height, "\(name): \(text) is cut")
                    if !largeText, PortfolioSmallAmountFixture.amounts.contains(text) {
                        XCTAssertEqual(
                            PortfolioSmallAmountFixture.lines(of: label), 1, "\(name): \(text) is broken over two lines"
                        )
                    }
                }
            }
            capture(parent.view, name: "\(name)-\(page)")

            let inset = table.adjustedContentInset
            let lowest = table.contentSize.height + inset.bottom - table.bounds.height
            guard table.contentOffset.y < lowest - 1 else { break }
            let step = (table.bounds.height - inset.top - inset.bottom) * 0.8
            table.setContentOffset(CGPoint(x: 0, y: min(lowest, table.contentOffset.y + step)), animated: false)
        }

        // Every amount is there in full, and the two that were wrong are gone.
        var expected = ["0.00053633", "0.00100842", "0.0008", "1234.567", "<0.00000001"]
        if lens == .token {
            expected += ["0"]
            XCTAssertTrue(seen.contains { $0.uppercased() == "0.0018084223 DOT" }, "\(name): \(seen.sorted())")
        }
        for amount in expected {
            XCTAssertTrue(seen.contains(amount), "\(name): \(amount) is missing from \(seen.sorted())")
        }
        // The factory words this line in the language of the device, whatever language the list is in.
        let transferable = PortfolioTestCopy.text("portfolio.asset.transferable", "1000.000")
        XCTAssertTrue(seen.contains(transferable), "\(name): \(transferable) is missing from \(seen.sorted())")
        XCTAssertFalse(seen.contains("0.001"), "\(name): 0.00053633 SOL and 0.0010084223 DOT read 0.001 before")
        XCTAssertFalse(seen.contains("0.000"), "\(name): a balance read 0.000 before")
    }

    private func isShown(_ view: UIView) -> Bool {
        !view.isHidden && view.alpha > 0.01 && (view.superview.map(isShown) ?? true)
    }

    private func settle(_ window: UIWindow, for seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        window.layoutIfNeeded()
    }

    /// Waits until no row of `table` is still rising into place and fading in, so that a picture shows every row
    /// where it comes to rest.
    private func waitForRise(of table: UITableView, in window: UIWindow, _ name: String) async {
        for _ in 0 ..< 100 {
            guard table.visibleCells.contains(where: { $0.layer.animationKeys()?.isEmpty == false }) else { return }
            await settle(window, for: 0.05)
        }
        XCTFail("\(name): the rows are still rising after five seconds")
    }

    private func capture(_ view: UIView, name: String) {
        let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// Small balances on real networks: SOL on Solana, DOT on three networks, KSM partly locked, and a trace of ETH.
enum PortfolioSmallAmountFixture {
    struct Holdings {
        let wallet: MetaAccountModel
        /// The asset with its free and frozen balance, in its smallest unit.
        let balances: [(ChainAsset, UInt64, UInt64)]
    }

    /// What the rows of `holdings` read.
    static let amounts: Set<String> = ["0.00053633", "0.00100842", "0.0008", "1234.567", "<0.00000001", "0"]

    static func holdings() throws -> Holdings {
        let registry = try SendNetworkFixture.assets()
        func coin(_ group: String, on network: String) throws -> ChainAsset {
            try XCTUnwrap(
                registry.first { $0.chain.name == network && CanonicalTokenGroupCatalog.bundled.group(for: $0)?.id == group },
                "\(group) on \(network)"
            )
        }
        let solana = UniversalWalletRegistry.solanaMainnet.chainId
        let sol = try XCTUnwrap(registry.first { $0.chain.chainId == solana && $0.asset.isUtility })
        let key = Data(repeating: 4, count: 32)
        let wallet = AccountGenerator.generateMetaAccount(with: [
            ChainAccountModel(
                chainId: solana, accountId: key, publicKey: key, cryptoType: CryptoType.ed25519.rawValue, ethereumBased: false
            )
        ])
        let currency = wallet.selectedCurrency
        for (priceId, price) in ["solana": "141.02", "polkadot": "4.18", "kusama": "14.07", "ethereum": "3310.40"] {
            CovJSelFixture.registerPrice(price, priceId: priceId, currency: currency)
        }

        let polkadot = try coin("dot", on: "Polkadot")
        let assetHub = try coin("dot", on: "Polkadot AssetHub")
        let people = try coin("dot", on: "Polkadot People")
        let kusama = try coin("ksm", on: "Kusama")
        let ethereum = try coin("eth", on: "Ethereum")
        return Holdings(wallet: wallet, balances: [
            // 0.00053633 SOL, which read "0.001".
            (sol, 536_330, 0),
            // 0.0010084223 and 0.0008 DOT, and a network without any: 0.0018084223 DOT in all.
            (polkadot, 10_084_223, 0),
            (assetHub, 8_000_000, 0),
            (people, 0, 0),
            // 1234.5678 KSM, of which 1000 can be sent.
            (kusama, 1_234_567_800_000_000, 234_567_800_000_000),
            // 0.00000000123456789 ETH, less than the eighth decimal.
            (ethereum, 1_234_567_890, 0)
        ])
    }

    /// A registry coin with its own network, and a price when one is given.
    static func coin(_ symbol: String, precision: UInt16, price: String? = nil) -> ChainAsset {
        let id = "small-amount-\(symbol.lowercased())-\(UUID().uuidString.lowercased())"
        let asset = AssetModel(
            id: id,
            name: symbol,
            symbol: symbol,
            precision: precision,
            icon: nil,
            price: price.flatMap { Decimal(string: $0) },
            fiatDayChange: nil,
            currencyId: id,
            existentialDeposit: nil,
            color: nil,
            isUtility: true,
            isNative: true,
            staking: nil,
            purchaseProviders: nil,
            type: nil,
            ethereumType: nil,
            priceProvider: nil,
            coingeckoPriceId: price == nil ? nil : id
        )
        if let price, let priceId = asset.priceId {
            // The price id is this asset's alone, so it meets no other test.
            CovJSelFixture.registerPrice(price, priceId: priceId, currency: Currency.defaultCurrency())
        }
        return ChainAsset(chain: CovHSendFixtures.chain(name: "Small \(symbol)", assets: [asset]), asset: asset)
    }

    /// The Wallet tab's list, built by the factory the app uses.
    static func list(
        wallet: MetaAccountModel,
        balances: [(ChainAsset, UInt64, UInt64)],
        locale: Locale,
        lens: PortfolioLens
    ) -> ChainAssetListViewModel {
        var accountInfos: [ChainAssetKey: AccountInfo?] = [:]
        for (asset, free, frozen) in balances {
            guard let account = wallet.fetch(for: asset.chain.accountRequest()) else {
                XCTFail("No account on \(asset.chain.name)")
                continue
            }
            accountInfos[asset.uniqueKey(accountId: account.accountId)] = AccountInfo(
                nonce: 0, consumers: 0, providers: 1,
                data: AccountData(free: BigUInt(free), reserved: 0, frozen: BigUInt(frozen))
            )
        }
        return ChainAssetListViewModelFactory(assetBalanceFormatterFactory: AssetBalanceFormatterFactory()).buildViewModel(
            wallet: wallet,
            chainAssets: balances.map(\.0),
            locale: locale,
            accountInfos: accountInfos,
            chainsWithIssue: [],
            shouldRunManageAssetAnimate: false,
            displayType: .assetChains,
            chainSettings: [],
            networkFilter: nil,
            search: nil,
            lens: lens
        )
    }

    /// The same list with no icon to fetch and the home's search field and chips.
    static func withoutIcons(_ list: ChainAssetListViewModel) -> ChainAssetListViewModel {
        let sections = list.networkSections.map { section in
            AssetNetworkSectionViewModel(
                id: section.id, chainId: section.chainId, kind: section.kind, networkName: section.networkName,
                ecosystemName: section.ecosystemName, address: section.address, fiatSubtotal: section.fiatSubtotal,
                syncStatus: section.syncStatus, detectedCount: section.detectedCount,
                rows: section.rows.map(rowWithoutIcons), parentSectionId: section.parentSectionId
            )
        }
        func group(_ row: TokenGroupRowViewModel) -> TokenGroupRowViewModel {
            let model = row.model
            return TokenGroupRowViewModel(
                model: TokenGroupRowModel(
                    id: model.id, symbol: model.symbol, name: model.name, icon: nil, amount: model.amount,
                    fiat: model.fiat, unpricedNetworkCount: model.unpricedNetworkCount, children: model.children,
                    zeroChildren: model.zeroChildren, isSingleNetwork: model.isSingleNetwork
                ),
                amountText: row.amountText,
                fiatText: row.fiatText
            )
        }
        var copy = ChainAssetListViewModel(
            displayState: .defaultList(cells: list.displayState.rows.map(rowWithoutIcons), withAnimate: false),
            networkSections: sections
        )
        copy.walletId = list.walletId
        copy.lens = list.lens
        copy.showsDiscovery = true
        copy.networkChips = list.networkChips
        copy.tokenRows = list.tokenRows.map(group)
        copy.zeroTokenRows = list.zeroTokenRows.map(group)
        copy.tokenChildCells = list.tokenChildCells.mapValues(rowWithoutIcons)
        copy.exclusions = list.exclusions
        return copy
    }

    static func rowWithoutIcons(_ row: ChainAccountBalanceCellViewModel) -> ChainAccountBalanceCellViewModel {
        ChainAccountBalanceCellViewModel(
            assetContainsChainAssets: row.assetContainsChainAssets,
            chainIconViewViewModel: .init(maxImagesCount: 0, chainImages: []),
            chainAsset: row.chainAsset,
            metadataTrust: row.metadataTrust,
            assetName: row.assetName,
            assetInfo: row.assetInfo,
            imageViewModel: nil,
            balanceString: row.balanceString,
            priceAttributedString: row.priceAttributedString,
            totalAmountString: row.totalAmountString,
            options: row.options,
            isColdBoot: row.isColdBoot,
            locale: row.locale,
            hideButtonIsVisible: row.hideButtonIsVisible,
            swipeActionsEnabled: row.swipeActionsEnabled,
            transferableString: row.transferableString
        )
    }

    /// One row of the list for a coin with a network of its own: `units` of its smallest unit, all free.
    static func row(
        _ symbol: String, precision: UInt16, units: UInt64, locale: Locale
    ) throws -> ChainAccountBalanceCellViewModel {
        let asset = coin(symbol, precision: precision, price: "56.12")
        let list = list(
            wallet: AccountGenerator.generateMetaAccount(), balances: [(asset, units, 0)], locale: locale, lens: .token
        )
        return rowWithoutIcons(try XCTUnwrap(list.networkSections.flatMap(\.rows).first, symbol))
    }

    static func isShown(_ view: UIView) -> Bool {
        !view.isHidden && view.alpha > 0.01 && (view.superview.map(isShown) ?? true)
    }

    /// A picture of the top `height` points of `view`, kept with the test's results.
    static func picture(of view: UIView, height: CGFloat, name: String) -> XCTAttachment {
        let bounds = CGRect(x: 0, y: 0, width: view.bounds.width, height: height)
        let image = UIGraphicsImageRenderer(bounds: bounds).image { context in
            // The window can be taller than the screen, and only this draws what lies beyond it.
            view.layer.render(in: context.cgContext)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        return attachment
    }

    /// How many lines the text of `label` takes at the width the label has.
    static func lines(of label: UILabel) -> Int {
        let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
        return Int((needed / label.font.lineHeight).rounded())
    }

    /// The width of the text of `label` on one line.
    static func width(ofTextIn label: UILabel) -> CGFloat {
        ((label.text ?? "") as NSString).size(withAttributes: [.font: label.font as Any]).width
    }

    static func labels(in view: UIView) -> [UILabel] {
        view.subviews.flatMap { subview -> [UILabel] in
            (subview as? UILabel).map { [$0] } ?? labels(in: subview)
        }
    }
}

private final class SmallAmountListOutput: ChainAssetListViewOutput {
    func didLoad(view _: ChainAssetListViewInput) {}
    func didSelectViewModel(_: ChainAccountBalanceCellViewModel) {}
    func didTapAction(actionType _: SwipableCellButtonType, viewModel _: ChainAccountBalanceCellViewModel) {}
    func didTapFunding(_: PortfolioFundingAction, walletId _: String) {}
    func didSelectLens(_: PortfolioLens, walletId _: String) {}
    func didTapTokenAction(actionType _: SwipableCellButtonType, groupId _: String, walletId _: String) {}
    func didPullToRefresh() {}
    func didTapManageAsset() {}
    func didTapHiddenAssetsNotIncluded() {}
    func didTapTestnetAssetsNotIncluded() {}
    func didTapReviewHiddenFunds() {}
    func didTapKeepHiddenFunds(assetKeys _: [AssetKey]) {}
    func didFinishManageAssetAnimate() {}
    func didTapResolveNetworkIssue(for _: ChainModel) {}
    func didTapResolveAccountIssue(for _: ChainModel) {}
}
