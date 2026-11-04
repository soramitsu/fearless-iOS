import SSFModels
import XCTest
@testable import fearless

@MainActor
final class ProfileWorkflowContractTests: XCTestCase {
    func testLoadingConnectsActualPresenterToInteractor() throws {
        let f = try ProfileWorkflowFixture()
        XCTAssertEqual(f.interactor.setupCount, 1)
        XCTAssertTrue(f.interactor.output === f.presenter)
        XCTAssertTrue(f.view.models.isEmpty)
    }

    func testWalletAloneDoesNotInventSelectedCurrency() async throws {
        let f = try ProfileWorkflowFixture(); f.presenter.didReceive(wallet: f.display.wallet)
        await f.drain(); XCTAssertTrue(f.view.models.isEmpty)
    }

    func testCurrencyAloneDoesNotInventSelectedWallet() async throws {
        let f = try ProfileWorkflowFixture(); f.presenter.didRecieve(selectedCurrency: .euro())
        await f.drain(); XCTAssertTrue(f.view.models.isEmpty)
    }

    func testWalletAndCurrencyProduceOneProfileWithExactWalletName() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        XCTAssertEqual(f.view.models.count, 1)
        XCTAssertEqual(try f.lastModel().profileUserViewModel.walletName, f.display.wallet.name)
        XCTAssertEqual(try f.display.row(.currency, in: f.lastModel()).accessoryTitle, "USD")
    }

    func testCurrencyBeforeWalletBuildsTheSelectedEuroProfile() async throws {
        let f = try ProfileWorkflowFixture(); f.presenter.didRecieve(selectedCurrency: .euro())
        f.presenter.didReceive(wallet: f.display.wallet); await f.drain()
        XCTAssertEqual(f.view.models.count, 1)
        XCTAssertEqual(try f.display.row(.currency, in: f.lastModel()).accessoryTitle, "EUR")
    }

    func testEveryNavigationOptionRoutesToItsOwnDestination() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        for option in ProfileOption.allCases {
            f.presenter.activateOption(option)
        }
        XCTAssertEqual(f.wireframe.events, ["walletConnect", "wallets", "currency", "language", "disclaimer", "pincode", "about", "assets", "ton", "iroha"])
        XCTAssertTrue(f.wireframe.walletOutput === f.presenter)
        XCTAssertEqual(f.wireframe.wallets.map(\.metaId), [f.display.wallet.metaId, f.display.wallet.metaId])
    }

    func testWalletDependentNavigationWaitsForAnActualWallet() throws {
        let f = try ProfileWorkflowFixture()
        f.presenter.activateAccountDetails()
        [.currency, .networkAssets, .tonConnect].forEach(f.presenter.activateOption)
        XCTAssertTrue(f.wireframe.events.isEmpty)
    }

    func testDetailsUseTheLatestSelectedWallet() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        let next = AccountGenerator.generateMetaAccount()
        f.presenter.didReceive(wallet: next); f.presenter.activateAccountDetails()
        XCTAssertEqual(f.wireframe.wallets.map(\.metaId), [next.metaId])
    }

    func testMissingTonAccountShowsTheCapabilityRequirement() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready(); f.presenter.activateOption(.tonConnect)
        XCTAssertEqual(f.wireframe.tonCapabilities, [false])
    }

    func testLegacyTonAccountEnablesTheTonDestination() async throws {
        let f = try ProfileWorkflowFixture(); f.display.wallet.legacyTonAccount = try LegacyNativeTonFixture.account()
        await f.ready(); f.presenter.activateOption(.tonConnect)
        XCTAssertEqual(f.wireframe.tonCapabilities, [true])
    }

    func testCanonicalAndUniversalTonAccountsEnableTheDestination() throws {
        for chainId in [UniversalWalletRegistry.tonMainnetRegistryEntry.chainId, "-239"] {
            let f = try ProfileWorkflowFixture()
            let account = ChainAccountModel(chainId: chainId, accountId: Data(repeating: 3, count: 32), publicKey: Data(repeating: 4, count: 32), cryptoType: 0, ethereumBased: false)
            f.presenter.didReceive(wallet: AccountGenerator.generateMetaAccount(with: [account]))
            f.presenter.activateOption(.tonConnect)
            XCTAssertEqual(f.wireframe.tonCapabilities, [true], chainId)
        }
    }

    func testBiometryToggleTracksBothValuesWithoutNavigating() throws {
        let f = try ProfileWorkflowFixture()
        f.presenter.switcherValueChanged(isOn: true, index: Int(ProfileOption.biometry.rawValue))
        XCTAssertEqual(f.display.settings.biometryEnabled, true)
        f.presenter.switcherValueChanged(isOn: false, index: Int(ProfileOption.biometry.rawValue))
        XCTAssertEqual(f.display.settings.biometryEnabled, false); XCTAssertTrue(f.wireframe.events.isEmpty)
    }

    func testScoreToggleTracksBothValues() throws {
        let f = try ProfileWorkflowFixture()
        f.presenter.switcherValueChanged(isOn: false, index: Int(ProfileOption.accountScore.rawValue))
        XCTAssertEqual(f.display.settings.accountScoreEnabled, false)
        f.presenter.switcherValueChanged(isOn: true, index: Int(ProfileOption.accountScore.rawValue))
        XCTAssertEqual(f.display.settings.accountScoreEnabled, true)
    }

    func testUnrelatedAndUnknownSwitchTagsCannotChangePreferences() throws {
        let f = try ProfileWorkflowFixture(); f.display.settings.biometryEnabled = false; f.display.settings.accountScoreEnabled = false
        for tag in [Int(ProfileOption.currency.rawValue), Int.max] {
            f.presenter.switcherValueChanged(isOn: true, index: tag)
        }
        XCTAssertEqual(f.display.settings.biometryEnabled, false); XCTAssertEqual(f.display.settings.accountScoreEnabled, false)
    }

    func testLogoutFirstPresentsAChoiceWithoutDeletingTheWallet() throws {
        let f = try ProfileWorkflowFixture(); f.presenter.logout()
        let sheet = try XCTUnwrap(f.wireframe.sheets.first)
        XCTAssertEqual(sheet.actions.count, 2); XCTAssertFalse(sheet.title.isEmpty); XCTAssertFalse(sheet.message?.isEmpty ?? true)
        XCTAssertNil(sheet.actions[0].handler); XCTAssertNotNil(sheet.actions[1].handler)
        XCTAssertTrue(f.interactor.logoutCompletions.isEmpty); XCTAssertTrue(f.wireframe.events.isEmpty)
    }

    func testConfirmedLogoutRequiresPincodeBeforeDeletingAnything() throws {
        let f = try ProfileWorkflowFixture(); f.presenter.logout()
        try XCTUnwrap(f.wireframe.sheets.first?.actions.last?.handler)()
        XCTAssertEqual(f.wireframe.events, ["checkPincode"])
        XCTAssertTrue(f.wireframe.pincodeOutput === f.presenter)
        XCTAssertTrue(f.interactor.logoutCompletions.isEmpty)
    }

    func testSuccessfulPincodeWaitsForInteractorLogoutCompletion() async throws {
        let f = try ProfileWorkflowFixture(); f.presenter.didCheck()
        XCTAssertEqual(f.interactor.logoutCompletions.count, 1); XCTAssertTrue(f.wireframe.events.isEmpty)
        f.interactor.logoutCompletions[0](); await f.drain()
        XCTAssertEqual(f.wireframe.events, ["logout"])
    }

    func testClosingPincodeDoesNotLogOut() throws {
        let f = try ProfileWorkflowFixture(); f.presenter.close(view: f.view)
        XCTAssertEqual(f.wireframe.events, ["close"]); XCTAssertTrue(f.interactor.logoutCompletions.isEmpty)
    }

    func testAccountScoreForwardsExactAndMissingAddresses() throws {
        let f = try ProfileWorkflowFixture(); f.presenter.didTapAccountScore(address: "account-1"); f.presenter.didTapAccountScore(address: nil)
        XCTAssertEqual(f.wireframe.scoreAddresses, ["account-1", nil])
    }

    func testWalletManagementActionsRemainDistinct() throws {
        let f = try ProfileWorkflowFixture()
        f.presenter.showAddNewWallet(); f.presenter.showImportGoogle(); f.presenter.showGetPreinstalledWallet()
        XCTAssertEqual(f.wireframe.events, ["create", "backup", "preinstalled"])
    }

    func testHandledDataErrorDoesNotAlsoPresentAnUndefinedError() throws {
        let f = try ProfileWorkflowFixture(); let error = NSError(domain: "ProfileRead", code: 17)
        f.presenter.didReceiveUserDataProvider(error: error)
        XCTAssertEqual(f.wireframe.errors.count, 1); XCTAssertEqual(f.wireframe.errors.first as? NSError, error)
    }

    func testUnhandledDataErrorFallsBackExactlyOnce() throws {
        let f = try ProfileWorkflowFixture(); f.wireframe.errorHandled = false
        f.presenter.didReceiveUserDataProvider(error: NSError(domain: "ProfileRead", code: 17))
        XCTAssertEqual(f.wireframe.errors.count, 2)
        XCTAssertTrue(f.wireframe.errors[1] is CommonError)
    }

    func testBalancesFromOtherWalletsCannotPopulateCurrentProfile() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        f.presenter.didReceiveWalletBalances(.success(["other-wallet": f.display.balance()]))
        await f.drain(); XCTAssertEqual(try f.lastModel().profileUserViewModel.fiatBalance, "")
    }

    func testSelectedWalletBalanceUpdatesItsFiatAndDailyChange() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        f.presenter.didReceiveWalletBalances(.success([f.display.wallet.metaId: f.display.balance()]))
        await f.drain()
        XCTAssertEqual(try f.lastModel().profileUserViewModel.fiatBalance, f.display.model(balance: f.display.balance()).profileUserViewModel.fiatBalance)
        XCTAssertNotNil(try f.lastModel().profileUserViewModel.dayChange)
    }

    func testWalletReplacementCannotReuseThePreviousWalletBalance() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        f.presenter.didReceiveWalletBalances(.success([f.display.wallet.metaId: f.display.balance()]))
        await f.drain()
        let next = AccountGenerator.generateMetaAccount(); f.presenter.didReceive(wallet: next); await f.drain()
        XCTAssertEqual(try f.lastModel().profileUserViewModel.walletName, next.name)
        XCTAssertEqual(try f.lastModel().profileUserViewModel.fiatBalance, "")
        XCTAssertNil(try f.lastModel().profileUserViewModel.dayChange)
    }

    func testSameCurrencyWalletChangeRefreshesVisibleProfile() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready(); let previous = f.view.models.count
        let next = AccountGenerator.generateMetaAccount()
        f.presenter.processMetaAccountChanged(event: MetaAccountModelChangedEvent(account: next)); await f.drain()
        XCTAssertGreaterThan(f.view.models.count, previous)
        XCTAssertEqual(try f.lastModel().profileUserViewModel.walletName, next.name)
        XCTAssertTrue(f.interactor.currencies.isEmpty)
    }

    func testFailedBalanceRefreshKeepsTheLastConfirmedBalance() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        f.presenter.didReceiveWalletBalances(.success([f.display.wallet.metaId: f.display.balance()])); await f.drain()
        let confirmed = try f.lastModel().profileUserViewModel.fiatBalance; let count = f.view.models.count
        f.presenter.didReceiveWalletBalances(.failure(NSError(domain: "Offline", code: 1))); await f.drain()
        XCTAssertEqual(f.view.models.count, count); XCTAssertEqual(try f.lastModel().profileUserViewModel.fiatBalance, confirmed)
    }

    func testMissingAccountIssuesAppearAndClearOnTheWalletOption() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        let chain = SendPresenterFixture.chainAsset(chainId: "missing", symbol: "NAT", precision: 12).chain
        f.presenter.didReceiveMissingAccount(issues: [.missingAccount(chains: [chain])]); await f.drain()
        XCTAssertNotNil(try f.display.row(.accountList, in: f.lastModel()).accessoryImage)
        f.presenter.didReceiveMissingAccount(issues: []); await f.drain()
        XCTAssertNil(try f.display.row(.accountList, in: f.lastModel()).accessoryImage)
    }

    func testLocalizationOnlyRebuildsAnAlreadySetUpView() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready(); let count = f.view.models.count
        f.view.isSetup = false; f.presenter.applyLocalization(); await f.drain()
        XCTAssertEqual(f.view.models.count, count)
        f.view.isSetup = true; f.presenter.applyLocalization(); await f.drain()
        XCTAssertEqual(f.view.models.count, count + 1)
    }
}
