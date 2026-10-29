import BigInt
@testable import fearless
import SSFModels
import UIKit
import XCTest

final class BalanceInfoFactoryCoverageTests: XCTestCase {
    func testUnknownWalletHasZeroCurrencyAndNoDetailsAction() {
        let fixture = BalanceInfoFixture()
        for type in [
            BalanceInfoType.wallet(wallet: fixture.wallet),
            .networkManagement(wallet: fixture.wallet)
        ] {
            let model = fixture.model(type: type, balances: [:])
            XCTAssertEqual(model.balanceString, fixture.wallet.selectedCurrency.symbol + "0")
            XCTAssertFalse(model.infoButtonEnabled)
            XCTAssertNil(model.dayChangeAttributedString)
        }
    }

    func testUnknownAssetWalletHasZeroTokensAndNoDetailsAction() {
        let fixture = BalanceInfoFixture()
        let model = fixture.model(
            type: .chainAsset(wallet: fixture.wallet, chainAsset: fixture.asset),
            balances: [:]
        )
        XCTAssertEqual(model.balanceString, "0 TOK")
        XCTAssertFalse(model.infoButtonEnabled)
        XCTAssertNil(model.dayChangeAttributedString)
    }

    func testWalletHeaderUsesEnabledAssetFiatRatherThanAllAssets() {
        let fixture = BalanceInfoFixture()
        let balances = fixture.balances()
        let model = fixture.model(type: .wallet(wallet: fixture.wallet), balances: balances)
        XCTAssertTrue(model.balanceString.contains("12.34"))
        XCTAssertFalse(model.balanceString.contains("999"))
        XCTAssertFalse(model.infoButtonEnabled)
    }

    func testNetworkManagementMatchesWalletFiatSummary() {
        let fixture = BalanceInfoFixture()
        let balances = fixture.balances()
        let wallet = fixture.model(type: .wallet(wallet: fixture.wallet), balances: balances)
        let network = fixture.model(type: .networkManagement(wallet: fixture.wallet), balances: balances)
        XCTAssertEqual(network.balanceString, wallet.balanceString)
        XCTAssertEqual(network.dayChangeAttributedString, wallet.dayChangeAttributedString)
    }

    func testPositiveDailyChangeUsesGreenPercentAndNeutralFiat() throws {
        let fixture = BalanceInfoFixture()
        let model = fixture.model(type: .wallet(wallet: fixture.wallet), balances: fixture.balances())
        let attributed = try XCTUnwrap(model.dayChangeAttributedString)
        XCTAssertTrue(attributed.string.hasPrefix("+20%"))
        XCTAssertTrue(attributed.string.contains("(\(fixture.wallet.selectedCurrency.symbol)2)"))
        XCTAssertEqual(
            attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor,
            R.color.colorGreen()
        )
        XCTAssertEqual(
            attributed.attribute(
                .foregroundColor,
                at: attributed.length - 1,
                effectiveRange: nil
            ) as? UIColor,
            R.color.colorLightGray()
        )
    }

    func testNegativeDailyChangeDisplaysAbsoluteFiatAndRedPercent() throws {
        let fixture = BalanceInfoFixture()
        let model = fixture.model(
            type: .wallet(wallet: fixture.wallet),
            balances: fixture.balances(change: -0.1, value: -2)
        )
        let attributed = try XCTUnwrap(model.dayChangeAttributedString)
        XCTAssertTrue(attributed.string.hasPrefix("-10%"))
        XCTAssertFalse(attributed.string.contains("(-"))
        XCTAssertEqual(
            attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor,
            R.color.colorRed()
        )
    }

    func testAssetBalanceRespectsPrecisionAndRequestedDetailsAction() throws {
        let fixture = BalanceInfoFixture()
        let balances = try fixture.balances(amounts: [(fixture.asset, 1234)])
        for enabled in [false, true] {
            let model = fixture.model(
                type: .chainAsset(wallet: fixture.wallet, chainAsset: fixture.asset),
                balances: balances,
                enabled: enabled
            )
            XCTAssertEqual(model.balanceString, "12.340 TOK")
            XCTAssertEqual(model.infoButtonEnabled, enabled)
        }
    }

    func testAssetCannotReadAnotherWalletsBalance() throws {
        let fixture = BalanceInfoFixture()
        let other = AccountGenerator.generateMetaAccount()
        let balances = try fixture.balances(amounts: [(fixture.asset, 1234)])
        let model = fixture.model(
            type: .chainAsset(wallet: other, chainAsset: fixture.asset),
            balances: balances
        )
        XCTAssertEqual(model.balanceString, "0 TOK")
        XCTAssertFalse(model.infoButtonEnabled)
    }

    func testMissingAssetBalanceDoesNotBorrowAnotherChainsSameAssetId() throws {
        let fixture = BalanceInfoFixture()
        let other = SendPresenterFixture.chainAsset(chainId: "other", symbol: "TOK", precision: 2)
        let model = try fixture.model(
            type: .chainAsset(wallet: fixture.wallet, chainAsset: fixture.asset),
            balances: fixture.balances(amounts: [(other, 9999)])
        )
        XCTAssertEqual(model.balanceString, "0 TOK")
        XCTAssertTrue(model.infoButtonEnabled)
        XCTAssertNil(model.dayChangeAttributedString)
    }

    func testAssetGroupSumsPerChainPrecision() throws {
        let fixture = BalanceInfoFixture()
        let other = SendPresenterFixture.chainAsset(chainId: "other", symbol: "TOK", precision: 4)
        let balances = try fixture.balances(amounts: [(fixture.asset, 1234), (other, 6600)])
        let model = fixture.model(
            type: .chainAssets(chainAssets: [fixture.asset, other], wallet: fixture.wallet),
            balances: balances
        )
        XCTAssertEqual(model.balanceString, "13.000 TOK")
        XCTAssertTrue(model.infoButtonEnabled)
    }

    func testAssetGroupIgnoresUnavailableMemberWithoutLosingKnownBalance() throws {
        let fixture = BalanceInfoFixture()
        let other = SendPresenterFixture.chainAsset(chainId: "other", symbol: "TOK", precision: 4)
        let model = try fixture.model(
            type: .chainAssets(chainAssets: [fixture.asset, other], wallet: fixture.wallet),
            balances: fixture.balances(amounts: [(fixture.asset, 1234)])
        )
        XCTAssertEqual(model.balanceString, "12.340 TOK")
    }

    func testEmptyAssetGroupHasAZeroAmountWithoutSymbol() {
        let fixture = BalanceInfoFixture()
        let model = fixture.model(
            type: .chainAssets(chainAssets: [], wallet: fixture.wallet),
            balances: fixture.balances(),
            enabled: false
        )
        XCTAssertEqual(model.balanceString, "0")
        XCTAssertFalse(model.infoButtonEnabled)
        XCTAssertNil(model.dayChangeAttributedString)
    }

    func testAssetGroupWithMissingWalletKeepsKnownSymbol() {
        let fixture = BalanceInfoFixture()
        let model = fixture.model(
            type: .chainAssets(chainAssets: [fixture.asset], wallet: fixture.wallet),
            balances: [:]
        )
        XCTAssertEqual(model.balanceString, "0 TOK")
        XCTAssertFalse(model.infoButtonEnabled)
    }

    func testBalanceRespectsLocaleDecimalSeparator() throws {
        let fixture = BalanceInfoFixture()
        let model = try fixture.model(
            type: .chainAsset(wallet: fixture.wallet, chainAsset: fixture.asset),
            balances: fixture.balances(amounts: [(fixture.asset, 1234)]),
            locale: Locale(identifier: "de_DE")
        )
        XCTAssertTrue(model.balanceString.contains("12,34"))
    }

    func testWalletDustUsesCurrencyThresholdWithoutChangingStoredBalance() throws {
        let fixture = BalanceInfoFixture()
        let amount = try XCTUnwrap(Decimal(string: "0.000000000000119584"))
        let balance = WalletBalanceInfo(
            totalFiatValue: amount, enabledAssetFiatBalance: amount,
            dayChangePercent: -0.034, dayChangeValue: -amount, currency: .defaultCurrency(),
            prices: [], accountInfos: [:]
        )
        let model = fixture.model(type: .wallet(wallet: fixture.wallet), balances: [fixture.wallet.metaId: balance])
        XCTAssertEqual(model.balanceString, "<\u{00a0}$0.01")
        XCTAssertTrue(model.dayChangeAttributedString?.string.contains("(<\u{00a0}$0.01)") == true)
        XCTAssertTrue(model.dayChangeAttributedString?.string.hasPrefix("-") == true)
        XCTAssertEqual(balance.enabledAssetFiatBalance, amount)
        XCTAssertEqual(balance.dayChangeValue, -amount)
    }

    func testLargeWalletSummaryKeepsUnabridgedAccessibilityAmount() {
        let fixture = BalanceInfoFixture()
        let balance = WalletBalanceInfo(
            totalFiatValue: 123_456_789, enabledAssetFiatBalance: 123_456_789,
            dayChangePercent: 0, dayChangeValue: 0, currency: .defaultCurrency(),
            prices: [], accountInfos: [:]
        )
        let model = fixture.model(
            type: .networkManagement(wallet: fixture.wallet), balances: [fixture.wallet.metaId: balance]
        )
        XCTAssertEqual(model.balanceAccessibilityLabel, "$123,456,789")
        if #available(iOS 18.0, *) {
            XCTAssertEqual(model.balanceString, "$123.45M")
        }
    }
}

final class WalletFiatFormatterTests: XCTestCase {
    func testZeroRemainsZeroAndOrdinaryAmountsRoundDownToMinorUnits() {
        let formatter = WalletFiatFormatter(currency: .defaultCurrency(), locale: Locale(identifier: "en_US"))
        XCTAssertEqual(formatter.stringFromDecimal(0), "$0")
        XCTAssertEqual(formatter.stringFromDecimal(0.01), "$0.01")
        XCTAssertEqual(formatter.stringFromDecimal(1234.569), "$1,234.56")
        XCTAssertNil(formatter.stringFromDecimal(.nan))
        XCTAssertNil(formatter.fullStringFromDecimal(.nan))
    }

    func testPositiveAndNegativeDustAreNotReportedAsZero() {
        let formatter = WalletFiatFormatter(currency: .defaultCurrency(), locale: Locale(identifier: "en_US"))
        XCTAssertEqual(formatter.stringFromDecimal(0.000001), "<\u{00a0}$0.01")
        XCTAssertEqual(formatter.stringFromDecimal(-0.000001), ">\u{00a0}-$0.01")
    }

    func testCurrencyWithZeroOrThreeMinorDigitsUsesItsOwnThreshold() {
        let yen = Currency(id: "jpy", symbol: "¥", name: "Japanese Yen", icon: "")
        let dinar = Currency(id: "kwd", symbol: "KWD", name: "Kuwaiti Dinar", icon: "")
        let yenFormatter = WalletFiatFormatter(currency: yen, locale: Locale(identifier: "ja_JP"))
        let dinarFormatter = WalletFiatFormatter(currency: dinar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(yenFormatter.stringFromDecimal(0.5), "<\u{00a0}¥1")
        XCTAssertEqual(yenFormatter.stringFromDecimal(1234.9), "¥1,234")
        XCTAssertTrue(dinarFormatter.stringFromDecimal(0.00001)?.contains("0.001") == true)
        XCTAssertTrue(dinarFormatter.stringFromDecimal(1.2349)?.contains("1.234") == true)
    }

    func testCurrencyPositionAndDecimalSeparatorFollowLocaleChanges() {
        let formatter = WalletFiatFormatter(currency: .euro(), locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(formatter.stringFromDecimal(1234.569), "1.234,56\u{00a0}€")
        XCTAssertEqual(formatter.stringFromDecimal(0.000001), "<\u{00a0}0,01\u{00a0}€")
        formatter.locale = Locale(identifier: "en_US")
        XCTAssertEqual(formatter.stringFromDecimal(1234.569), "€1,234.56")
    }

    func testLargeAmountHasLocalizedCompactSummaryAndUnabridgedValue() {
        let formatter = WalletFiatFormatter(currency: .defaultCurrency(), locale: Locale(identifier: "ja_JP"))
        XCTAssertEqual(formatter.fullStringFromDecimal(123_456_789.123), "$123,456,789.12")
        if #available(iOS 18.0, *) {
            XCTAssertEqual(formatter.stringFromDecimal(123_456_789.123), "$1.23億")
        }
    }

    func testProfileWalletListAndBackupUseTheSameDustSummary() throws {
        let fixture = ProfileDisplayFixture()
        let balance = WalletBalanceInfo(
            totalFiatValue: 0.000001, enabledAssetFiatBalance: 0.000001,
            dayChangePercent: -0.03, dayChangeValue: -0.000001, currency: .defaultCurrency(),
            prices: [], accountInfos: [:]
        )
        let locale = Locale(identifier: "en_US")
        let profile = fixture.model(locale: locale, balance: balance).profileUserViewModel
        let selector = try XCTUnwrap(WalletsManagmentViewModelFactory(
            assetBalanceFormatterFactory: AssetBalanceFormatterFactory(), accountScoreFetcher: fixture.statistics
        ).buildViewModel(
            viewType: .wallets, from: [ManagedMetaAccountModel(info: fixture.wallet, isSelected: true)],
            balances: [fixture.wallet.metaId: balance], locale: locale
        ).first)
        let backup = BackupWalletViewModelFactory(accountScoreFetcher: fixture.statistics, settings: fixture.settings)
            .createViewModel(
                from: fixture.wallet, locale: locale, balance: balance, exportOptions: [.mnemonic], backupAccounts: nil
            )
            .profileUserViewModel
        for model in [profile, selector, backup] {
            XCTAssertEqual(model.fiatBalance, "<\u{00a0}$0.01")
            XCTAssertTrue(model.dayChange?.string.hasPrefix("-3%") == true)
            XCTAssertTrue(model.dayChange?.string.contains("(<\u{00a0}$0.01)") == true)
        }
    }
}

struct BalanceInfoFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let asset = SendPresenterFixture.chainAsset(chainId: "relay", symbol: "TOK", precision: 2)
    let factory = BalanceInfoViewModelFactory(assetBalanceFormatterFactory: AssetBalanceFormatterFactory())

    func model(
        type: BalanceInfoType,
        balances: WalletBalanceInfos,
        enabled: Bool = true,
        locale: Locale = Locale(identifier: "en_US")
    ) -> BalanceInfoViewModel {
        factory.buildBalanceInfo(with: type, balances: balances, infoButtonEnabled: enabled, locale: locale)
    }

    func balances(
        change: Decimal = 0.2,
        value: Decimal = 2,
        infos: [ChainAssetKey: AccountInfo?] = [:]
    ) -> WalletBalanceInfos {
        [wallet.metaId: WalletBalanceInfo(
            totalFiatValue: 999, enabledAssetFiatBalance: Decimal(string: "12.34") ?? 0,
            dayChangePercent: change, dayChangeValue: value, currency: wallet.selectedCurrency,
            prices: [], accountInfos: infos
        )]
    }

    func balances(amounts: [(ChainAsset, BigUInt)]) throws -> WalletBalanceInfos {
        let accountId = try XCTUnwrap(wallet.substrateAccountId)
        let infos = Dictionary(uniqueKeysWithValues: amounts.map { asset, amount in
            (asset.uniqueKey(accountId: accountId), Optional(AccountInfo(ethBalance: amount)))
        })
        return balances(infos: infos)
    }
}
