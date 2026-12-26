import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BackupRestoreOwnershipTests: XCTestCase {
    func testCloudAuthorizationFailureStopsLoadingAndAllowsExplicitRetry() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        f.presenter.didContinueButtonTapped()
        f.presenter.showGoogleIssueError()
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertTrue(f.input.requests.isEmpty)
        let action = try XCTUnwrap(f.router.alerts.first?.actions.first)
        action.handler?()
        XCTAssertEqual(f.input.signIns, 1)
        f.presenter.didContinueButtonTapped()
        XCTAssertEqual(f.input.backups.count, 2)
        XCTAssertEqual(f.view.starts, 2)
    }

    func testHeldCloudRetryCannotSignInAfterBack() throws {
        let f = try BackupRestoreFixture()
        f.presenter.showGoogleIssueError()
        let action = try XCTUnwrap(f.router.alerts.first?.actions.first)
        f.presenter.didBackButtonTapped()
        action.handler?()
        XCTAssertEqual(f.router.dismissed, 1)
        XCTAssertEqual(f.input.signIns, 0)
        XCTAssertTrue(f.input.backups.isEmpty)
    }

    func testReplacementWhileLoadingStartsAllowsAnExplicitNewReview() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        let owner = BackupRestoreOwnerView()
        let replacement = BackupRestoreOwnerView()
        f.presenter.didLoad(view: owner)
        owner.onStart = { [weak presenter = f.presenter, weak replacement] in
            if let replacement {
                presenter?.didLoad(view: replacement)
            }
        }
        f.presenter.didContinueButtonTapped()
        XCTAssertTrue(f.input.backups.isEmpty)
        f.presenter.didContinueButtonTapped()
        XCTAssertEqual(f.input.backups.count, 1)
        XCTAssertEqual(f.input.backups.first?.account.address, f.accounts[0].account.address)
        XCTAssertEqual(f.input.backups.first?.password, BackupRestoreFixture.password)
    }

    func testDuplicateImportCompletionCannotNavigateTwice() throws {
        let f = try BackupRestoreFixture()
        try f.receive(BackupRestoreFixture.seed())
        f.presenter.didCompleteAccountImport()
        f.presenter.didCompleteAccountImport()
        XCTAssertEqual(f.router.imported.count, 1)
    }

    func testImportFailureAllowsAnExplicitNewPasswordReview() throws {
        let f = try BackupRestoreFixture()
        try f.receive(BackupRestoreFixture.seed())
        f.presenter.didReceiveAccountImport(error: NSError(domain: "synthetic-import", code: 7))
        XCTAssertEqual(f.router.errors.count, 1)
        XCTAssertTrue(f.router.imported.isEmpty)
        f.presenter.didContinueButtonTapped()
        XCTAssertEqual(f.input.backups.count, 2)
    }

    func testPendingDecryptionCannotImportThroughAReplacementView() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        f.presenter.didContinueButtonTapped()
        let replacement = BackupRestoreOwnerView()
        f.presenter.didLoad(view: replacement)
        f.presenter.didReceiveBackup(result: .success(BackupRestoreFixture.seed()))
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(replacement.stops, 0)
    }

    func testPendingImportCannotNavigateThroughAReplacementView() throws {
        let f = try BackupRestoreFixture()
        try f.receive(BackupRestoreFixture.seed())
        let replacement = BackupRestoreOwnerView()
        f.presenter.didLoad(view: replacement)
        f.presenter.didCompleteAccountImport()
        XCTAssertTrue(f.router.imported.isEmpty)
    }

    func testDismissalWhileLoadingStartsPreventsDecryption() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        let owner = BackupRestoreOwnerView()
        f.presenter.didLoad(view: owner)
        owner.onStart = { [weak presenter = f.presenter] in presenter?.didBackButtonTapped() }
        f.presenter.didContinueButtonTapped()
        XCTAssertEqual(f.router.dismissed, 1)
        XCTAssertTrue(f.input.backups.isEmpty)
    }

    func testDismissalWhileLoadingStopsPreventsImport() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        let owner = BackupRestoreOwnerView()
        f.presenter.didLoad(view: owner)
        owner.onStop = { [weak presenter = f.presenter] in presenter?.didBackButtonTapped() }
        f.presenter.didContinueButtonTapped()
        f.presenter.didReceiveBackup(result: .success(BackupRestoreFixture.seed()))
        XCTAssertEqual(f.router.dismissed, 1)
        XCTAssertTrue(f.input.requests.isEmpty)
    }

    func testReplacementWhileLoadingStopsCannotImportOldReview() throws {
        let f = try BackupRestoreFixture()
        try f.password()
        let owner = BackupRestoreOwnerView()
        let replacement = BackupRestoreOwnerView()
        f.presenter.didLoad(view: owner)
        owner.onStop = { [weak presenter = f.presenter, weak replacement] in
            if let replacement {
                presenter?.didLoad(view: replacement)
            }
        }
        f.presenter.didContinueButtonTapped()
        f.presenter.didReceiveBackup(result: .success(BackupRestoreFixture.seed()))
        XCTAssertTrue(f.input.requests.isEmpty)
        XCTAssertEqual(replacement.stops, 0)
    }
}

final class BackupRestoreOwnerView: UIViewController, BackupPasswordViewInput {
    var stops = 0
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    func didReceive(walletName _: String) {}
    func setPasswordInputViewModel(_: InputViewModelProtocol) {}
    func didStartLoading() {
        onStart?()
    }

    func didStopLoading() {
        stops += 1; onStop?()
    }
}
