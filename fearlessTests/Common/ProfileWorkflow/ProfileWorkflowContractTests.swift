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
        let f = try ProfileWorkflowFixture(); f.display.wallet.legacyTonAccount = try LegacyNativeTonFixture.account()
        await f.ready()
        for option in ProfileOption.allCases {
            f.presenter.activateOption(option)
        }
        var expected = ["walletConnect", "wallets", "currency", "language", "disclaimer", "pincode", "about", "assets", "ton"]
        if IrohaConnectReleasePolicy.production.isEnabled { expected.append("iroha") }
        expected.append(contentsOf: ["previousData", "emergencyMaterial"])
        XCTAssertEqual(f.wireframe.events, expected)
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

    /// The shown wallet with a TON account of its own.
    private func withTonAccount(_ wallet: MetaAccountModel) -> MetaAccountModel {
        wallet.replacingChainAccounts([ChainAccountModel(
            chainId: UniversalWalletRegistry.tonMainnetRegistryEntry.chainId, accountId: Data(repeating: 3, count: 32),
            publicKey: Data(repeating: 3, count: 32), cryptoType: 1, ethereumBased: false
        )])
    }

    func testMissingTonAccount_whenAuthorized_thenIsAddedAndTonConnectOpens() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        XCTAssertEqual(try f.display.row(.tonConnect, in: f.lastModel()).accessoryTitle, "TON account required")
        f.presenter.activateOption(.tonConnect)
        f.presenter.activateOption(.tonConnect)
        XCTAssertEqual(f.wireframe.events, ["authorizeAccounts"], "A second tap waits for the first")
        XCTAssertEqual(f.enroller.wallets, [f.display.wallet])

        f.enroller.completions[0](.success(withTonAccount(f.display.wallet))); await f.drain()
        XCTAssertEqual(f.wireframe.events, ["authorizeAccounts", "ton"])
        XCTAssertNil(try f.display.row(.tonConnect, in: f.lastModel()).accessoryTitle)
        f.presenter.activateOption(.tonConnect)
        XCTAssertEqual(f.wireframe.events, ["authorizeAccounts", "ton", "ton"], "Nothing is missing any more")
    }

    func testMissingTonAccount_whenAuthorizationIsDeclined_thenNothingIsRead() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready(); f.wireframe.accountAuthorization = false
        f.presenter.activateOption(.tonConnect)
        XCTAssertEqual(f.wireframe.events, ["authorizeAccounts"])
        XCTAssertTrue(f.enroller.wallets.isEmpty)
    }

    func testMissingTonAccount_whenTheUnlockAddsItFirst_thenTonConnectOpensAtOnce() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        let completed = withTonAccount(f.display.wallet)
        f.wireframe.onAccountAuthorization = {
            f.presenter.processMetaAccountChanged(event: MetaAccountModelChangedEvent(account: completed))
        }
        f.presenter.activateOption(.tonConnect)
        XCTAssertEqual(f.wireframe.events, ["authorizeAccounts", "ton"])
        XCTAssertTrue(f.enroller.wallets.isEmpty)
    }

    func testMissingTonAccount_whenNoPhraseIsStored_thenThePhraseOrAnotherWalletIsOffered() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        for (index, expected) in ["phraseImport", "wallets"].enumerated() {
            f.presenter.activateOption(.tonConnect)
            f.enroller.completions[index](.failure(UniversalWalletStoredSeedAdopter.AdoptionError.storedWalletSeedUnavailable))
            let sheet = try XCTUnwrap(f.wireframe.sheets.last)
            XCTAssertTrue(sheet.message?.contains("TON") == true)
            XCTAssertEqual(sheet.actions.count, 2)
            sheet.actions[index].handler?(); sheet.dismissCompletion?()
            XCTAssertEqual(f.wireframe.events.last, expected)
        }
        XCTAssertEqual(f.wireframe.phraseImportWallets, [f.display.wallet])
        XCTAssertFalse(f.wireframe.events.contains("ton")); XCTAssertTrue(f.wireframe.errors.isEmpty)
    }

    func testMissingTonAccount_whenTheWalletIsAnEthereumKeyAlone_thenSaysSoWithoutAuthorization() async throws {
        let f = try ProfileWorkflowFixture(); f.display.wallet = CovHAssetListFixture.evmOnlyWallet(); await f.ready()
        f.presenter.activateOption(.tonConnect)
        let sheet = try XCTUnwrap(f.wireframe.sheets.last)
        XCTAssertEqual(sheet.message, R.string.localizable.tonAccountUnsupportedMessage(preferredLanguages: ["en"]))
        XCTAssertTrue(f.wireframe.events.isEmpty); XCTAssertTrue(f.enroller.wallets.isEmpty)
        sheet.actions.first?.handler?(); sheet.dismissCompletion?()
        XCTAssertEqual(f.wireframe.events, ["wallets"])
    }

    func testMissingTonAccount_whenTheKeychainFails_thenShowsAnErrorAndCanBeRetried() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready(); f.presenter.activateOption(.tonConnect)
        f.enroller.completions[0](.failure(NSError(domain: "keychain", code: 1)))
        XCTAssertEqual(f.wireframe.errors.count, 1); XCTAssertTrue(f.wireframe.sheets.isEmpty)
        f.presenter.activateOption(.tonConnect)
        XCTAssertEqual(f.enroller.wallets.count, 2)
    }

    func testMissingTonAccount_whenTheWalletIsSwitchedMeanwhile_thenNothingOpensForTheOther() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready(); f.presenter.activateOption(.tonConnect)
        let next = AccountGenerator.generateMetaAccount(); f.presenter.didReceive(wallet: next)
        f.enroller.completions[0](.success(withTonAccount(f.display.wallet))); await f.drain()
        XCTAssertEqual(f.wireframe.events, ["authorizeAccounts"])
        f.presenter.activateAccountDetails()
        XCTAssertEqual(f.wireframe.wallets.map(\.metaId), [next.metaId])
    }

    func testTonAccountAddedInTheBackground_whenProfileIsShown_thenTheRowIsRefreshed() async throws {
        let f = try ProfileWorkflowFixture(); await f.ready()
        let completed = withTonAccount(f.display.wallet)
        f.presenter.processMetaAccountChanged(event: MetaAccountModelChangedEvent(account: completed)); await f.drain()
        XCTAssertNil(try f.display.row(.tonConnect, in: f.lastModel()).accessoryTitle)
    }

    func testLegacyTonAccountEnablesTheTonDestination() async throws {
        let f = try ProfileWorkflowFixture(); f.display.wallet.legacyTonAccount = try LegacyNativeTonFixture.account()
        await f.ready(); f.presenter.activateOption(.tonConnect)
        XCTAssertEqual(f.wireframe.events, ["ton"])
    }

    func testCanonicalAndUniversalTonAccountsEnableTheDestination() throws {
        for chainId in [UniversalWalletRegistry.tonMainnetRegistryEntry.chainId, "-239"] {
            let f = try ProfileWorkflowFixture()
            let account = ChainAccountModel(chainId: chainId, accountId: Data(repeating: 3, count: 32), publicKey: Data(repeating: 4, count: 32), cryptoType: 0, ethereumBased: false)
            f.presenter.didReceive(wallet: AccountGenerator.generateMetaAccount(with: [account]))
            f.presenter.activateOption(.tonConnect)
            XCTAssertEqual(f.wireframe.events, ["ton"], chainId)
        }
    }

    func testBiometryToggleTracksBothValuesWithoutNavigating() throws {
        let f = try ProfileWorkflowFixture()
        f.presenter.switcherValueChanged(isOn: true, index: Int(ProfileOption.biometry.rawValue))
        XCTAssertEqual(f.display.settings.biometryEnabled, true)
        f.presenter.switcherValueChanged(isOn: false, index: Int(ProfileOption.biometry.rawValue))
        XCTAssertEqual(f.display.settings.biometryEnabled, false); XCTAssertTrue(f.wireframe.events.isEmpty)
    }

    func testUnrelatedAndUnknownSwitchTagsCannotChangePreferences() throws {
        let f = try ProfileWorkflowFixture(); f.display.settings.biometryEnabled = false
        for tag in [Int(ProfileOption.currency.rawValue), Int.max] {
            f.presenter.switcherValueChanged(isOn: true, index: tag)
        }
        XCTAssertEqual(f.display.settings.biometryEnabled, false)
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
        XCTAssertEqual(f.view.models.count, previous)
        f.presenter.didReceive(wallet: next); await f.drain()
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
