import SSFCloudStorage
import XCTest
@testable import fearless

@MainActor
final class BackupWalletCloudContractTests: XCTestCase {
    func testExistingBackupRequiresConfirmationBeforeRemoval() throws {
        let fixture = try removalFixture()
        XCTAssertEqual(fixture.router.sheets.count, 1)
        XCTAssertEqual(fixture.router.sheets[0].actions.count, 2)
        XCTAssertEqual(fixture.interactor.removals, 0)
        XCTAssertTrue(fixture.router.passwords.isEmpty)
    }

    func testCancelRemovalHasNoPersistenceSideEffect() throws {
        let fixture = try removalFixture()
        fixture.router.sheets[0].actions[0].handler?()
        XCTAssertEqual(fixture.interactor.removals, 0)
        XCTAssertEqual(fixture.view?.loadingStarts, 0)
    }

    func testConfirmedRemovalStartsLoadingAndCallsTheInteractorOnce() throws {
        let fixture = try removalFixture()
        fixture.router.sheets[0].actions[1].handler?()
        XCTAssertEqual(fixture.interactor.removals, 1)
        XCTAssertEqual(fixture.view?.loadingStarts, 1)
    }

    func testSuccessfulRemovalClearsOnlyThisWalletAndRefreshesTheModel() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.receiveAccounts([fixture.wallet.backupAddress, "unrelated", fixture.wallet.backupAddress])
        let stops = fixture.view?.loadingStops ?? 0
        fixture.presenter.didReceiveRemove(result: .success(()))
        fixture.drain(self)
        XCTAssertEqual(fixture.factory.inputs.last?.accounts?.map(\.address), ["unrelated"])
        XCTAssertEqual(fixture.view?.loadingStops, stops + 1)
        XCTAssertEqual(fixture.router.successes.count, 1)
        XCTAssertTrue(fixture.router.errors.isEmpty)
    }

    func testFailedRemovalPreservesTheExistingBackupForRetry() throws {
        let fixture = try removalFixture()
        let before = fixture.factory.inputs.count
        fixture.presenter.didReceiveRemove(result: .failure(CommonError.internal))
        XCTAssertEqual(fixture.factory.inputs.count, before)
        XCTAssertEqual(fixture.factory.inputs.last?.accounts?.map(\.address), [fixture.wallet.backupAddress])
        XCTAssertEqual(fixture.router.errors.count, 1)
        XCTAssertTrue(fixture.router.successes.isEmpty)
    }

    func testExtensionBackupFailureShowsAnExplanationInsteadOfGenericError() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceiveRemove(result: .failure(FearlessExtensionError.cantRemoveExtensionBackup))
        XCTAssertEqual(fixture.router.sheets.count, 1)
        XCTAssertEqual(
            fixture.router.sheets[0].message,
            R.string.localizable.removeBackupExtensionErrorMessage(preferredLanguages: ["en"])
        )
        XCTAssertNotNil(fixture.router.sheets[0].closeAction)
        XCTAssertTrue(fixture.router.errors.isEmpty)
    }

    func testMissingBackupFailureUsesTheErrorPresenter() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceiveRemove(result: .failure(FearlessExtensionError.backupNotFound))
        XCTAssertEqual(fixture.router.errors.count, 1)
        XCTAssertTrue(fixture.router.sheets.isEmpty)
    }

    func testOtherWalletBackupDoesNotOfferToDeleteIt() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.receiveAccounts(["unrelated"])
        fixture.select(0)
        XCTAssertEqual(fixture.router.passwords.count, 1)
        XCTAssertTrue(fixture.router.sheets.isEmpty)
        XCTAssertEqual(fixture.interactor.removals, 0)
    }

    func testCloudFailureStopsLoadingClearsAccountsAndOffersRetry() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.receiveAccounts([fixture.wallet.backupAddress])
        let stops = fixture.view?.loadingStops ?? 0
        fixture.presenter.didReceiveBackupAccounts(result: .failure(CommonError.internal))
        XCTAssertEqual(fixture.view?.loadingStops, stops + 1)
        XCTAssertNil(fixture.factory.inputs.last?.accounts)
        XCTAssertEqual(fixture.logger.errorCount, 1)
        XCTAssertEqual(fixture.router.sheets.count, 1)
        XCTAssertEqual(fixture.router.sheets[0].actions.count, 1)
    }

    func testCloudRetryActionRequestsANewAccountRead() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceiveBackupAccounts(result: .failure(CommonError.internal))
        fixture.router.sheets[0].actions[0].handler?()
        XCTAssertEqual(fixture.interactor.refreshes, 1)
        XCTAssertTrue(fixture.router.passwords.isEmpty)
    }

    func testDismissingCloudFailureDoesNotPretendAuthorizationSucceeded() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceiveBackupAccounts(result: .failure(CommonError.internal))
        fixture.router.sheets[0].dismissCompletion?()
        fixture.presenter.viewDidAppear()
        XCTAssertEqual(fixture.interactor.refreshes, 1)
        XCTAssertEqual(fixture.view?.loadingStarts, 1)
    }

    private func removalFixture() throws -> BackupWalletContractFixture {
        let fixture = try BackupWalletContractFixture()
        fixture.receiveAccounts([fixture.wallet.backupAddress])
        fixture.select(0)
        return fixture
    }
}
