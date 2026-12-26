import XCTest
@testable import fearless

@MainActor
final class BackupWalletCloudOrderingTests: XCTestCase {
    func testLateDismissalOfAnOlderFailureCannotSuppressANewerFailedRetry() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceiveBackupAccounts(result: .failure(CommonError.internal))
        let oldAlert = try XCTUnwrap(fixture.router.sheets.first)
        try XCTUnwrap(oldAlert.actions.first?.handler)()
        XCTAssertEqual(fixture.interactor.refreshes, 1)
        fixture.presenter.didReceiveBackupAccounts(result: .failure(CommonError.internal))
        XCTAssertEqual(fixture.router.sheets.count, 2)
        oldAlert.dismissCompletion?()
        fixture.presenter.viewDidAppear()
        XCTAssertNil(fixture.factory.inputs.last?.accounts)
        XCTAssertEqual(fixture.interactor.refreshes, 2)
        XCTAssertEqual(fixture.view?.loadingStarts, 1)
        fixture.drain(self)
    }

    func testLateDismissalAfterASuccessfulRetryKeepsTheCurrentAuthorizedAccounts() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceiveBackupAccounts(result: .failure(CommonError.internal))
        let oldAlert = try XCTUnwrap(fixture.router.sheets.first)
        try XCTUnwrap(oldAlert.actions.first?.handler)()
        fixture.receiveAccounts([fixture.wallet.backupAddress])
        oldAlert.dismissCompletion?()
        fixture.presenter.viewDidAppear()
        XCTAssertEqual(fixture.factory.inputs.last?.accounts?.map(\.address), [fixture.wallet.backupAddress])
        XCTAssertEqual(fixture.interactor.refreshes, 1)
        XCTAssertEqual(fixture.view?.loadingStarts, 0)
        XCTAssertEqual(fixture.router.sheets.count, 1)
        fixture.drain(self)
    }
}
