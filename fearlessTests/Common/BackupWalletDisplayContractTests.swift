import XCTest
import UIKit
import SoraKeystore
import SSFCloudStorage
import SSFModels
import SSFUtils
@testable import fearless

@MainActor
final class BackupWalletDisplayContractTests: XCTestCase {
    func testUnknownCloudInventoryDoesNotInventBackupOrRemovalActions() {
        let f = BackupDisplayFixture()
        XCTAssertEqual(f.model(options: [.mnemonic]).profileOptionViewModel.map(\.title), ["Show mnemonic phrase"])
        XCTAssertTrue(f.model(options: []).profileOptionViewModel.isEmpty)
    }

    func testEveryExportChoiceHasItsOwnTitleAndNavigationAccessory() {
        let f = BackupDisplayFixture()
        let rows = f.model(options: [.mnemonic, .seed, .keystore]).profileOptionViewModel
        XCTAssertEqual(rows.map(\.title), ["Show mnemonic phrase", "Show Raw Seed", "Export JSON"])
        for row in rows {
            XCTAssertNotNil(row.icon)
            XCTAssertNil(row.accessoryTitle)
            XCTAssertNil(row.accessoryImage)
            XCTAssertNil(row.option)
            guard case .arrow = row.accessoryType else { return XCTFail("Export navigates to a review screen") }
        }
    }

    func testRequestedExportSubsetRetainsOrderWithoutAddingUnavailableMaterial() {
        let f = BackupDisplayFixture()
        XCTAssertEqual(f.model(options: [.keystore, .mnemonic]).profileOptionViewModel.map(\.title), ["Export JSON", "Show mnemonic phrase"])
    }

    func testKnownEmptyCloudInventoryOffersBackupEvenWhenNoLocalExportIsAvailable() {
        let f = BackupDisplayFixture()
        XCTAssertEqual(f.model(options: [], accounts: []).profileOptionViewModel.map(\.title), ["Backup to Google"])
    }

    func testExactWalletBackupMatchOffersRemovalWithoutOfferingAnotherBackup() {
        let f = BackupDisplayFixture()
        let rows = f.model(options: [], accounts: [OpenBackupAccount(address: f.wallet.backupAddress)]).profileOptionViewModel
        XCTAssertEqual(rows.map(\.title), ["Delete Google backup"])
        XCTAssertNotNil(rows.first?.icon)
    }

    func testUnrelatedCloudAccountDoesNotPermitRemovingThisWalletBackup() {
        let f = BackupDisplayFixture()
        XCTAssertEqual(f.model(options: [], accounts: [OpenBackupAccount(address: "unrelated")]).profileOptionViewModel.map(\.title), ["Backup to Google"])
    }

    func testDuplicateCloudMatchesStillProduceOnlyOneRemovalAction() {
        let f = BackupDisplayFixture()
        let account = OpenBackupAccount(address: f.wallet.backupAddress)
        XCTAssertEqual(f.model(options: [], accounts: [account, account]).profileOptionViewModel.map(\.title), ["Delete Google backup"])
    }

    func testCloudActionFollowsExportsWithoutChangingTheirRowOrder() {
        let f = BackupDisplayFixture()
        XCTAssertEqual(f.model(options: [.seed, .keystore], accounts: []).profileOptionViewModel.map(\.title), ["Show Raw Seed", "Export JSON", "Backup to Google"])
    }

    func testSameNameWalletWithDifferentAccountCannotInheritCloudRemovalAction() {
        let f = BackupDisplayFixture()
        let other = BackupDisplayFixture.wallet(byte: 0x22)
        XCTAssertEqual(other.name, f.wallet.name)
        XCTAssertNotEqual(other.backupAddress, f.wallet.backupAddress)
        let first = f.model(wallet: f.wallet, options: [], accounts: [OpenBackupAccount(address: f.wallet.backupAddress)])
        let second = f.model(wallet: other, options: [], accounts: [OpenBackupAccount(address: f.wallet.backupAddress)])
        XCTAssertEqual(first.profileOptionViewModel.map(\.title), ["Delete Google backup"])
        XCTAssertEqual(second.profileOptionViewModel.map(\.title), ["Backup to Google"])
    }

    func testUserRowKeepsUnicodeWalletNameAndDoesNotMarkBackupScreenAsSelected() throws {
        let f = BackupDisplayFixture()
        let wallet = f.wallet.replacingName("保管 👩🏽‍💻 Savings")
        let row = f.model(wallet: wallet).profileUserViewModel
        XCTAssertEqual(row.walletName, "保管 👩🏽‍💻 Savings")
        XCTAssertFalse(row.isSelected)
        XCTAssertEqual(try XCTUnwrap(row.accountScoreViewModel).address, "0x" + String(repeating: "11", count: 20))
    }

    func testMissingBalanceRemainsUnknownWithoutFabricatedZeroOrDayChange() {
        let f = BackupDisplayFixture()
        let row = f.model().profileUserViewModel
        XCTAssertEqual(row.fiatBalance, "")
        XCTAssertNil(row.dayChange)
    }

    func testKnownZeroBalanceIsDisplayedAndRemainsDistinctFromUnknown() throws {
        let f = BackupDisplayFixture()
        let row = f.model(balance: f.balance(total: 0, enabled: 0, change: 0, delta: 0)).profileUserViewModel
        XCTAssertEqual(row.fiatBalance, "$0")
        XCTAssertNotNil(row.dayChange)
        XCTAssertTrue(try XCTUnwrap(row.dayChange).string.contains("($0)"))
    }

    func testWalletTotalIsDisplayedInsteadOfEnabledAssetSubtotal() {
        let f = BackupDisplayFixture()
        let row = f.model(balance: f.balance(total: Decimal(125) / 10, enabled: 9999)).profileUserViewModel
        XCTAssertEqual(row.fiatBalance, "$12.5")
    }

    func testBalanceCurrencyWinsOverWalletSelectedCurrency() {
        let f = BackupDisplayFixture()
        let row = f.model(balance: f.balance(total: Decimal(125) / 10, currency: .euro())).profileUserViewModel
        XCTAssertEqual(f.wallet.selectedCurrency.id, "usd")
        XCTAssertEqual(row.fiatBalance, "€12.5")
    }

    func testRequestedLocaleControlsDecimalSeparator() {
        let f = BackupDisplayFixture()
        let row = f.model(locale: Locale(identifier: "de_DE"), balance: f.balance(total: Decimal(125) / 10, currency: .euro())).profileUserViewModel
        XCTAssertEqual(row.fiatBalance, "€12,5")
    }

    func testPositiveDayChangeHasPositivePercentAndGreenPercentRange() throws {
        let f = BackupDisplayFixture()
        let change = try XCTUnwrap(f.model(balance: f.balance(change: Decimal(2) / 100, delta: Decimal(35) / 10)).profileUserViewModel.dayChange)
        XCTAssertEqual(change.string, "+2% ($3.5)")
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor), try XCTUnwrap(R.color.colorGreen()))
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? UIColor), try XCTUnwrap(R.color.colorStrokeGray()))
    }

    func testNegativeDayChangeKeepsLossSignAndAbsoluteCurrencyMagnitude() throws {
        let f = BackupDisplayFixture()
        let change = try XCTUnwrap(f.model(balance: f.balance(change: -Decimal(2) / 100, delta: -Decimal(35) / 10)).profileUserViewModel.dayChange)
        XCTAssertEqual(change.string, "-2% ($3.5)")
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor), try XCTUnwrap(R.color.colorRed()))
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? UIColor), try XCTUnwrap(R.color.colorStrokeGray()))
    }

    func testLogoutRemainsAvailableWithoutExportOrCloudOptions() {
        let f = BackupDisplayFixture()
        let row = f.model(options: []).logoutViewModel
        XCTAssertEqual(row.title, "Logout")
        XCTAssertNotNil(row.icon)
        XCTAssertNil(row.accessoryTitle)
        guard case .arrow = row.accessoryType else { return XCTFail("Logout must navigate to confirmation") }
    }

    func testDisabledAccountScoringKeepsAddressButDoesNotStartARequest() throws {
        let f = BackupDisplayFixture()
        XCTAssertTrue(try XCTUnwrap(f.model().profileUserViewModel.accountScoreViewModel).scoringEnabled)
        f.settings.accountScoreEnabled = false
        let row = try XCTUnwrap(f.model().profileUserViewModel.accountScoreViewModel)
        XCTAssertFalse(row.scoringEnabled)
        XCTAssertEqual(row.address, "0x" + String(repeating: "11", count: 20))
        XCTAssertEqual(f.fetcher.requests, [])
    }

    func testAbsentEthereumAddressDisablesScoringWithoutInventingAnAccount() throws {
        let f = BackupDisplayFixture()
        let wallet = f.wallet.replacingEthereumAddress(nil)
        let row = try XCTUnwrap(f.model(wallet: wallet).profileUserViewModel.accountScoreViewModel)
        XCTAssertNil(row.address)
        XCTAssertFalse(row.scoringEnabled)
        XCTAssertEqual(f.fetcher.requests, [])
    }

    func testRebuildingForUpdatedInventoryDoesNotMutateEarlierViewModelOrSettings() {
        let f = BackupDisplayFixture()
        let before = f.model(options: [], accounts: [])
        let after = f.model(options: [], accounts: [OpenBackupAccount(address: f.wallet.backupAddress)])
        XCTAssertEqual(before.profileOptionViewModel.map(\.title), ["Backup to Google"])
        XCTAssertEqual(after.profileOptionViewModel.map(\.title), ["Delete Google backup"])
        XCTAssertEqual(f.settings.writes, 0)
        XCTAssertEqual(f.fetcher.requests, [])
    }
}

@MainActor
private final class BackupDisplayFixture {
    let wallet = BackupDisplayFixture.wallet()
    let fetcher = BackupDisplayStatistics()
    let settings = BackupDisplaySettings()
    lazy var factory = BackupWalletViewModelFactory(accountScoreFetcher: fetcher, settings: settings)

    static func wallet(byte: UInt8 = 0x11) -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(metaId: "display-\(byte)", name: "Display wallet",
            substrateAccountId: Data(repeating: byte, count: 32), substrateCryptoType: 0,
            substratePublicKey: Data(repeating: byte, count: 32), ethereumAddress: Data(repeating: byte, count: 20),
            ethereumPublicKey: Data(repeating: byte, count: 20), chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: true, unusedChainIds: nil, selectedCurrency: .defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: true, favouriteChainIds: [])
    }

    func balance(total: Decimal = 12, enabled: Decimal = 7, change: Decimal = 0,
                 delta: Decimal = 0, currency: Currency = .defaultCurrency()) -> WalletBalanceInfo {
        WalletBalanceInfo(totalFiatValue: total, enabledAssetFiatBalance: enabled, dayChangePercent: change,
                          dayChangeValue: delta, currency: currency, prices: [], accountInfos: [:])
    }

    func model(wallet supplied: fearless.MetaAccountModel? = nil, locale: Locale = Locale(identifier: "en_US"),
               balance: WalletBalanceInfo? = nil, options: [ExportOption] = [.mnemonic, .seed, .keystore],
               accounts: [OpenBackupAccount]? = nil) -> ProfileViewModelProtocol {
        factory.createViewModel(from: supplied ?? wallet, locale: locale, balance: balance,
                                exportOptions: options, backupAccounts: accounts)
    }
}

private final class BackupDisplayStatistics: AccountStatisticsFetching {
    var requests: [String] = []
    func subscribeForStatistics(address: String) async throws -> AsyncThrowingStream<AccountStatisticsResponse, Error> {
        requests.append(address)
        return AsyncThrowingStream { $0.finish() }
    }
    func fetchStatistics(address: String) async throws -> AccountStatisticsResponse? {
        requests.append(address)
        return nil
    }
}

private final class BackupDisplaySettings: SettingsManagerProtocol {
    private var values: [String: Any] = [:]
    var writes = 0
    func set(value: Bool, for key: String) { set(anyValue: value, for: key) }
    func set(value: Int, for key: String) { set(anyValue: value, for: key) }
    func set(value: Double, for key: String) { set(anyValue: value, for: key) }
    func set(value: String, for key: String) { set(anyValue: value, for: key) }
    func set(value: Data, for key: String) { set(anyValue: value, for: key) }
    func set(anyValue: Any, for key: String) { values[key] = anyValue; writes += 1 }
    func bool(for key: String) -> Bool? { values[key] as? Bool }
    func integer(for key: String) -> Int? { values[key] as? Int }
    func double(for key: String) -> Double? { values[key] as? Double }
    func string(for key: String) -> String? { values[key] as? String }
    func data(for key: String) -> Data? { values[key] as? Data }
    func anyValue(for key: String) -> Any? { values[key] }
    func removeValue(for key: String) { values.removeValue(forKey: key); writes += 1 }
    func removeAll() { values.removeAll(); writes += 1 }
}
