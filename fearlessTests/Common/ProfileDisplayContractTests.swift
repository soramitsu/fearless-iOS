import SSFModels
import UIKit
import XCTest
@testable import fearless

final class ProfileDisplayContractTests: XCTestCase {
    func testUnknownBalanceKeepsWalletNameWithoutInventingFiatOrDailyChange() {
        let fixture = ProfileDisplayFixture()
        let user = fixture.model().profileUserViewModel
        XCTAssertEqual(user.walletName, fixture.wallet.name)
        XCTAssertEqual(user.fiatBalance, "")
        XCTAssertNil(user.dayChange)
        XCTAssertFalse(user.isSelected)
    }

    func testEveryAvailableDestinationAppearsOnceInStableOrder() {
        let fixture = ProfileDisplayFixture()
        XCTAssertEqual(fixture.model().profileOptionViewModel.compactMap(\.option), [
            .walletConnect, .accountList, .currency, .language, .polkaswapDisclaimer,
            .changePincode, .about, .accountScore, .networkAssets, .tonConnect, .irohaConnect
        ])
    }

    func testTouchIdAvailabilityAddsItsSwitchInTheExpectedPosition() throws {
        let fixture = ProfileDisplayFixture(); fixture.biometry.availableBiometryType = .touchId
        let model = fixture.model()
        XCTAssertEqual(model.profileOptionViewModel.compactMap(\.option), ProfileOption.allCases)
        let row = try fixture.row(.biometry, in: model)
        XCTAssertEqual(row.title, "Touch ID"); XCTAssertNotNil(row.icon)
        XCTAssertFalse(try fixture.switchValue(row))
    }

    func testFaceIdUsesItsOwnTitleAndCurrentEnabledPreference() throws {
        let fixture = ProfileDisplayFixture(); fixture.biometry.availableBiometryType = .faceId
        fixture.settings.biometryEnabled = true
        let row = try fixture.row(.biometry)
        XCTAssertEqual(row.title, "Face ID"); XCTAssertNotNil(row.icon)
        XCTAssertTrue(try fixture.switchValue(row))
    }

    func testBiometryPreferenceChangesAreReflectedOnRebuild() throws {
        let fixture = ProfileDisplayFixture(); fixture.biometry.availableBiometryType = .touchId
        fixture.settings.biometryEnabled = true
        XCTAssertTrue(try fixture.switchValue(fixture.row(.biometry)))
        fixture.settings.biometryEnabled = false
        XCTAssertFalse(try fixture.switchValue(fixture.row(.biometry)))
    }

    func testUnavailableBiometryDoesNotExposeAuthenticationAction() {
        let fixture = ProfileDisplayFixture(); fixture.settings.biometryEnabled = true
        XCTAssertFalse(fixture.model().profileOptionViewModel.contains { $0.option == .biometry })
        XCTAssertEqual(fixture.biometry.authenticationCalls, 0)
    }

    func testAccountScorePreferenceDefaultsOnThenTracksBothChanges() throws {
        let fixture = ProfileDisplayFixture()
        XCTAssertTrue(try fixture.switchValue(fixture.row(.accountScore)))
        fixture.settings.accountScoreEnabled = false
        XCTAssertFalse(try fixture.switchValue(fixture.row(.accountScore)))
        fixture.settings.accountScoreEnabled = true
        XCTAssertTrue(try fixture.switchValue(fixture.row(.accountScore)))
    }

    func testBuildingProfileDoesNotAuthenticateOrFetchStatistics() {
        let fixture = ProfileDisplayFixture(); fixture.settings.accountScoreEnabled = true
        fixture.biometry.availableBiometryType = .faceId
        _ = fixture.model()
        XCTAssertEqual(fixture.biometry.authenticationCalls, 0)
        XCTAssertTrue(fixture.statistics.requests.isEmpty)
    }

    func testCurrencySubtitleTracksSelectedCurrencyRatherThanWalletDefault() throws {
        let fixture = ProfileDisplayFixture()
        XCTAssertEqual(try fixture.row(.currency, in: fixture.model()).accessoryTitle, "USD")
        XCTAssertEqual(try fixture.row(.currency, in: fixture.model(currency: .euro())).accessoryTitle, "EUR")
    }

    func testLanguageSubtitleUsesRequestedDisplayLocale() throws {
        let fixture = ProfileDisplayFixture()
        let english = try fixture.row(.language, in: fixture.model()).accessoryTitle
        let japanese = try fixture.row(.language, in: fixture.model(locale: Locale(identifier: "ja"))).accessoryTitle
        XCTAssertEqual(english, "English")
        XCTAssertNotEqual(english, japanese)
        XCTAssertFalse(japanese?.isEmpty ?? true)
    }

    func testLocaleChangeKeepsDestinationsAndRefreshesLocalizedTitles() throws {
        let fixture = ProfileDisplayFixture(); let english = fixture.model()
        let japanese = fixture.model(locale: Locale(identifier: "ja"))
        XCTAssertEqual(
            english.profileOptionViewModel.compactMap(\.option),
            japanese.profileOptionViewModel.compactMap(\.option)
        )
        XCTAssertNotEqual(
            try fixture.row(.accountList, in: english).title,
            try fixture.row(.accountList, in: japanese).title
        )
    }

    func testMissingAccountIssueShowsWarningOnlyOnWalletRow() throws {
        let fixture = ProfileDisplayFixture()
        let chain = SendPresenterFixture.chainAsset(chainId: "missing", symbol: "NAT", precision: 12).chain
        let model = fixture.model(issues: [.missingAccount(chains: [chain])])
        XCTAssertNotNil(try fixture.row(.accountList, in: model).accessoryImage)
        XCTAssertTrue(
            model.profileOptionViewModel.filter { $0.option != .accountList }
                .allSatisfy { $0.accessoryImage == nil }
        )
    }

    func testResolvedAccountIssueClearsPreviousWarningOnRebuild() throws {
        let fixture = ProfileDisplayFixture()
        let chain = SendPresenterFixture.chainAsset(chainId: "missing", symbol: "NAT", precision: 12).chain
        _ = fixture.model(issues: [.missingAccount(chains: [chain])])
        XCTAssertNil(try fixture.row(.accountList).accessoryImage)
    }

    func testMissingTonAccountStillExposesExplicitAccountRequirement() throws {
        let fixture = ProfileDisplayFixture()
        XCTAssertNotNil(try fixture.row(.tonConnect).accessoryTitle)
        XCTAssertEqual(try fixture.row(.tonConnect).title, "TonConnect")
    }

    func testLegacyTonAccountRemovesMissingAccountWarning() throws {
        let fixture = ProfileDisplayFixture()
        fixture.wallet.legacyTonAccount = try LegacyNativeTonFixture.account()
        XCTAssertNil(try fixture.row(.tonConnect).accessoryTitle)
    }

    func testCanonicalAndUniversalTonChainAccountsRemoveMissingAccountWarning() throws {
        for chainId in [UniversalWalletRegistry.tonMainnetRegistryEntry.chainId, "-239"] {
            let fixture = ProfileDisplayFixture()
            let account = ChainAccountModel(
                chainId: chainId, accountId: Data(repeating: 3, count: 32),
                publicKey: Data(repeating: 4, count: 32), cryptoType: 0, ethereumBased: false
            )
            fixture.wallet = AccountGenerator.generateMetaAccount(with: [account])
            XCTAssertNil(try fixture.row(.tonConnect).accessoryTitle, chainId)
        }
    }

    func testIrohaDestinationIdentifiesItsSupportedNetwork() throws {
        let fixture = ProfileDisplayFixture()
        XCTAssertEqual(try fixture.row(.irohaConnect).title, "IrohaConnect")
        XCTAssertEqual(try fixture.row(.irohaConnect).accessoryTitle, "SORA 3")
    }

    func testLogoutIsSeparateFromDestinationRowsAndHasNoOptionIdentity() {
        let fixture = ProfileDisplayFixture(); let row = fixture.model().logoutViewModel
        XCTAssertNil(row.option); XCTAssertNotNil(row.icon); XCTAssertFalse(row.title.isEmpty)
        XCTAssertNil(row.accessoryTitle); XCTAssertNil(row.accessoryImage)
        guard case .arrow = row.accessoryType else { return XCTFail("Logout must remain a navigation action") }
    }

    func testBalanceUsesItsOwnCurrencyEvenIfCurrentPickerHasChanged() {
        let fixture = ProfileDisplayFixture()
        let model = fixture.model(currency: .defaultCurrency(), balance: fixture.balance(currency: .euro()))
        XCTAssertTrue(model.profileUserViewModel.fiatBalance?.contains("€") == true)
        XCTAssertFalse(model.profileUserViewModel.fiatBalance?.contains("$") == true)
    }

    func testPositiveDailyChangeUsesGreenPercentAndAbsoluteFiat() throws {
        let fixture = ProfileDisplayFixture()
        let value = try XCTUnwrap(fixture.model(balance: fixture.balance()).profileUserViewModel.dayChange)
        XCTAssertTrue(value.string.hasPrefix("+20%")); XCTAssertTrue(value.string.contains("($2)"))
        XCTAssertEqual(value.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, R.color.colorGreen())
        XCTAssertEqual(
            value.attribute(.foregroundColor, at: value.length - 1, effectiveRange: nil) as? UIColor,
            R.color.colorStrokeGray()
        )
    }

    func testNegativeDailyChangeUsesRedPercentWithoutDoubleNegativeFiat() throws {
        let fixture = ProfileDisplayFixture()
        let value = try XCTUnwrap(
            fixture.model(balance: fixture.balance(change: -0.1, value: -2)).profileUserViewModel
                .dayChange
        )
        XCTAssertTrue(value.string.hasPrefix("-10%")); XCTAssertTrue(value.string.contains("($2)"))
        XCTAssertFalse(value.string.contains("(-"))
        XCTAssertEqual(value.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, R.color.colorRed())
    }
}
