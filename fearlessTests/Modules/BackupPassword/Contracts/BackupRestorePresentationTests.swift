import SSFCloudStorage
import XCTest
@testable import fearless

@MainActor
final class BackupRestorePresentationTests: XCTestCase {
    func testLoadBindsSelectedWalletAndPasswordWithoutCloudWork() throws {
        let other = OpenBackupAccount(name: "Other wallet", address: "other-synthetic-address")
        let selected = BackupRestoreFixture.seed()
        let f = try BackupRestoreFixture(accounts: [.init(account: other, current: false), .init(account: selected, current: true)])
        XCTAssertEqual(f.view.names, try [XCTUnwrap(selected.name)])
        XCTAssertNotNil(f.view.model)
        XCTAssertFalse(try XCTUnwrap(f.view.model).inputHandler.completed)
        XCTAssertTrue(f.input.output === f.presenter)
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertTrue(f.input.backups.isEmpty)
    }

    func testUnnamedBackupDisplaysAddressWithoutInventingName() throws {
        let account = OpenBackupAccount(address: "synthetic-address-only")
        let f = try BackupRestoreFixture(accounts: [.init(account: account, current: true)])
        XCTAssertEqual(f.view.names, [account.address])
    }

    func testContinueForwardsExactSelectedAccountAndPassword() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        f.presenter.didContinueButtonTapped()
        XCTAssertEqual(f.input.backups.count, 1)
        XCTAssertTrue(try BackupCreateMaterialFactory.matchesReadback(XCTUnwrap(f.input.backups.first).account, expected: f.accounts[0].account))
        XCTAssertEqual(f.input.backups.first?.password, BackupRestoreFixture.password)
        XCTAssertEqual(f.view.starts, 1)
        XCTAssertTrue(f.input.requests.isEmpty)
    }

    func testEmptyPasswordCannotStartRestore() throws {
        let f = try BackupRestoreFixture()
        f.presenter.didContinueButtonTapped()
        XCTAssertTrue(f.input.backups.isEmpty)
        XCTAssertEqual(f.view.starts, 0)
    }

    func testMissingSelectionCannotLeaveLoadingActive() throws {
        let f = try BackupRestoreFixture(accounts: [])
        try f.password()
        f.presenter.didContinueButtonTapped()
        XCTAssertTrue(f.input.backups.isEmpty)
        XCTAssertEqual(f.view.starts, 0)
    }

    func testAmbiguousSelectionCannotChooseAnArbitraryBackup() throws {
        let f = try BackupRestoreFixture(accounts: [.init(account: BackupRestoreFixture.seed(), current: true), .init(account: OpenBackupAccount(address: "second-address"), current: true)])
        try f.password()
        f.presenter.didContinueButtonTapped()
        XCTAssertTrue(f.input.backups.isEmpty)
        XCTAssertEqual(f.view.starts, 0)
    }

    func testRepeatedContinueDoesNotLaunchConcurrentDecryptions() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        f.presenter.didContinueButtonTapped()
        f.presenter.didContinueButtonTapped()
        XCTAssertEqual(f.input.backups.count, 1)
        XCTAssertEqual(f.view.starts, 1)
    }

    func testRestoreFailureStopsLoadingAndAllowsExplicitRetry() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        f.presenter.didContinueButtonTapped()
        f.presenter.didReceiveBackup(result: .failure(NSError(domain: "synthetic-restore", code: 17)))
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertEqual(f.router.errors.count, 1)
        XCTAssertTrue(f.input.requests.isEmpty)
        f.presenter.didContinueButtonTapped()
        XCTAssertEqual(f.input.backups.count, 2)
    }

    func testUnsolicitedBackupCannotImportWithoutPasswordReview() throws {
        let f = try BackupRestoreFixture()
        f.presenter.didReceiveBackup(result: .success(BackupRestoreFixture.seed()))
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(f.view.stops, 0)
    }

    func testDuplicateBackupCallbackCannotImportWalletTwice() throws {
        let f = try BackupRestoreFixture()
        let account = BackupRestoreFixture.seed()
        try f.receive(account)
        f.presenter.didReceiveBackup(result: .success(account))
        XCTAssertEqual(f.input.requests.count, 1)
        XCTAssertEqual(f.view.stops, 1)
    }

    func testJsonRestoreUsesPasswordCapturedWhenDecryptionStarted() throws {
        let account = BackupRestoreFixture.json()
        let f = try BackupRestoreFixture(accounts: [.init(account: account, current: true)])
        try f.password("synthetic-password-A")
        f.presenter.didContinueButtonTapped()
        try f.password("synthetic-password-B")
        f.presenter.didReceiveBackup(result: .success(account))
        XCTAssertEqual(f.input.backups.first?.password, "synthetic-password-A")
        let request = try XCTUnwrap(f.input.requests.first)
        guard case let .keystore(data) = request.source else { return XCTFail("Expected reviewed keystore") }
        XCTAssertEqual(data.substratePassword, "synthetic-password-A")
        XCTAssertEqual(data.ethereumPassword, "synthetic-password-A")
    }

    func testCallbackAfterBackCannotImportADismissedBackupReview() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        f.presenter.didContinueButtonTapped()
        f.presenter.didBackButtonTapped()
        f.presenter.didReceiveBackup(result: .success(BackupRestoreFixture.seed()))
        XCTAssertEqual(f.router.dismissed, 1)
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertTrue(f.router.imported.isEmpty)
    }

    func testGoogleRetryIsExplicitAndDoesNotStartRestore() throws {
        let f = try BackupRestoreFixture()
        f.presenter.showGoogleIssueError()
        XCTAssertEqual(f.input.signIns, 0)
        let alert = try XCTUnwrap(f.router.alerts.first)
        XCTAssertEqual(alert.title, R.string.localizable.noAccessToGoogle(preferredLanguages: ["en"]))
        XCTAssertEqual(alert.actions.count, 1)
        XCTAssertEqual(alert.actions[0].title, R.string.localizable.tryAgain(preferredLanguages: ["en"]))
        alert.actions[0].handler?()
        XCTAssertEqual(f.input.signIns, 1)
        XCTAssertTrue(f.input.backups.isEmpty)
    }

    func testHeldGoogleRetryActionDoesNotRetainPresenter() throws {
        var f: BackupRestoreFixture? = try BackupRestoreFixture()
        f?.presenter.showGoogleIssueError()
        let action = try XCTUnwrap(f?.router.alerts.first?.actions.first)
        weak var presenter = f?.presenter
        let input = f?.input
        f = nil
        XCTAssertNil(presenter)
        action.handler?()
        XCTAssertEqual(input?.signIns, 0)
    }

    func testBackDismissesWithoutStartingRestore() throws {
        let f = try BackupRestoreFixture()
        f.presenter.didBackButtonTapped()
        XCTAssertEqual(f.router.dismissed, 1)
        XCTAssertTrue(f.input.backups.isEmpty)
    }

    func testCompletionPreservesBackupOrderAndSelectedIdentity() throws {
        let first = BackupRestoreFixture.seed()
        let second = OpenBackupAccount(address: "second-synthetic-address")
        let f = try BackupRestoreFixture(accounts: [.init(account: first, current: true), .init(account: second, current: false)])
        try f.receive(first)
        f.presenter.didCompleteAccountImport()
        XCTAssertEqual(f.router.imported.count, 1)
        let result = try XCTUnwrap(f.router.imported.first)
        XCTAssertEqual(result.map { $0.account.address }, [first.address, second.address])
        XCTAssertEqual(result.map(\.current), [true, false])
    }

    func testUnsolicitedImportCompletionCannotNavigate() throws {
        let f = try BackupRestoreFixture()
        f.presenter.didCompleteAccountImport()
        XCTAssertTrue(f.router.imported.isEmpty)
    }
}
