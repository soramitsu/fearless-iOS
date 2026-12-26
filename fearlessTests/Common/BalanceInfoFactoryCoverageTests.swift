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

    func testPositiveDailyChangeUsesPriceUpColorAndNeutralFiat() throws {
        let fixture = BalanceInfoFixture()
        let model = fixture.model(type: .wallet(wallet: fixture.wallet), balances: fixture.balances())
        let attributed = try XCTUnwrap(model.dayChangeAttributedString)
        XCTAssertTrue(attributed.string.hasPrefix("+20%"))
        XCTAssertTrue(attributed.string.contains("(\(fixture.wallet.selectedCurrency.symbol)2)"))
        XCTAssertEqual(
            attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor,
            FWSunlit.Palette.priceUp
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

    func testNegativeDailyChangeDisplaysAbsoluteFiatAndPriceDownColor() throws {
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
            FWSunlit.Palette.priceDown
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
        let model = fixture.model(
            type: .chainAsset(wallet: fixture.wallet, chainAsset: fixture.asset),
            balances: try fixture.balances(amounts: [(other, 9999)])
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
        let model = fixture.model(
            type: .chainAssets(chainAssets: [fixture.asset, other], wallet: fixture.wallet),
            balances: try fixture.balances(amounts: [(fixture.asset, 1234)])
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
        let model = fixture.model(
            type: .chainAsset(wallet: fixture.wallet, chainAsset: fixture.asset),
            balances: try fixture.balances(amounts: [(fixture.asset, 1234)]),
            locale: Locale(identifier: "de_DE")
        )
        XCTAssertTrue(model.balanceString.contains("12,34"))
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
            dayChangePercent: change, dayChangeValue: value, totalDayChangePercent: change, totalDayChangeValue: value, currency: wallet.selectedCurrency,
            prices: [], accountInfos: infos, exclusions: PortfolioExclusions()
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
