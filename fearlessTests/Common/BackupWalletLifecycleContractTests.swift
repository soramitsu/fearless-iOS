import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class BackupWalletLifecycleContractTests: XCTestCase {
    func testLoadInstallsOutputAndDeliversTheFactoryModel() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.drain(self)
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertTrue(fixture.interactor.output === fixture.presenter)
        XCTAssertEqual(fixture.factory.inputs.count, 1)
        XCTAssertEqual(fixture.factory.inputs[0].wallet.metaId, fixture.wallet.metaId)
        XCTAssertEqual(fixture.view?.models.map { $0.profileUserViewModel.walletName }, ["render-1"])
    }

    func testPresenterDoesNotRetainItsView() throws {
        let fixture = try BackupWalletContractFixture()
        weak var view = fixture.view
        fixture.view = nil
        fixture.drain(self)
        XCTAssertNil(view)
    }

    func testBackDismissesThroughTheRouter() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.backButtonDidTapped()
        XCTAssertEqual(fixture.router.dismissals, 1)
        XCTAssertTrue(fixture.router.exports.isEmpty)
    }

    func testFirstAppearanceLoadsCloudAccounts() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.viewDidAppear()
        XCTAssertEqual(fixture.interactor.refreshes, 1)
        XCTAssertEqual(fixture.view?.loadingStarts, 1)
    }

    func testAuthorizedAppearanceDoesNotReloadCloudAccounts() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.receiveAccounts([])
        fixture.presenter.viewDidAppear()
        XCTAssertEqual(fixture.interactor.refreshes, 0)
        XCTAssertEqual(fixture.view?.loadingStarts, 0)
    }

    func testBackupCompletionRefreshesAndShowsSuccessOnlyOnce() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.receiveAccounts([])
        fixture.presenter.backupDidComplete()
        XCTAssertEqual(fixture.interactor.refreshes, 1)
        XCTAssertTrue(fixture.router.successes.isEmpty)
        fixture.presenter.viewDidAppear()
        fixture.presenter.viewDidAppear()
        XCTAssertEqual(fixture.router.successes.count, 1)
        XCTAssertEqual(fixture.interactor.refreshes, 1)
    }

    func testNewExportOptionsReplaceThePreviousModelInputs() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceive(options: [.seed, .keystore])
        fixture.presenter.didReceive(options: [.mnemonic])
        fixture.drain(self)
        XCTAssertEqual(fixture.factory.inputs.last?.options, [.mnemonic])
        XCTAssertEqual(fixture.view?.models.last?.profileUserViewModel.walletName, "render-3")
    }

    func testBalancesUseOnlyTheCurrentWalletIdentifier() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceiveBalances(result: .success([
            fixture.wallet.identifier: fixture.balance(42), "another-wallet": fixture.balance(900)
        ]))
        XCTAssertEqual(fixture.factory.inputs.last?.balance?.totalFiatValue, 42)
    }

    func testAbsentWalletBalanceClearsAnEarlierValue() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceiveBalances(result: .success([fixture.wallet.identifier: fixture.balance(42)]))
        fixture.presenter.didReceiveBalances(result: .success(["another-wallet": fixture.balance(900)]))
        XCTAssertNil(fixture.factory.inputs.last?.balance)
    }

    func testBalanceFailureLogsWithoutInventingANewBalance() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceiveBalances(result: .success([fixture.wallet.identifier: fixture.balance(42)]))
        let count = fixture.factory.inputs.count
        fixture.presenter.didReceiveBalances(result: .failure(CommonError.internal))
        XCTAssertEqual(fixture.factory.inputs.count, count)
        XCTAssertEqual(fixture.factory.inputs.last?.balance?.totalFiatValue, 42)
        XCTAssertEqual(fixture.logger.errorCount, 1)
    }

    func testGeneralInteractorErrorIsLoggedWithoutNavigation() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceive(error: CommonError.internal)
        XCTAssertEqual(fixture.logger.errorCount, 1)
        XCTAssertTrue(fixture.router.exports.isEmpty)
        XCTAssertTrue(fixture.router.passwords.isEmpty)
    }

    func testLocalizationChangeRebuildsTheVisibleModel() throws {
        let fixture = try BackupWalletContractFixture()
        let count = fixture.factory.inputs.count
        fixture.presenter.localizationManager = try XCTUnwrap(LocalizationManager(localization: "ja"))
        fixture.presenter.applyLocalization()
        fixture.drain(self)
        XCTAssertGreaterThan(fixture.factory.inputs.count, count)
        XCTAssertTrue(fixture.factory.inputs.last?.locale.identifier.hasPrefix("ja") == true)
    }
}
