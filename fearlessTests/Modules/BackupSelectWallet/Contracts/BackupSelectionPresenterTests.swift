import SSFCloudStorage
import XCTest
@testable import fearless

@MainActor
final class BackupSelectionPresenterTests: XCTestCase {
    func testCachedWalletNamesKeepEveryAccountInOriginalOrder() throws {
        let f = try BackupSelectionFixture(accounts: BackupSelectionFixture.accounts())
        XCTAssertEqual(f.view.names, [["First wallet", "synthetic-unnamed", "Last wallet"]])
        XCTAssertEqual(f.input.fetches, 0)
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertTrue(f.input.output === f.presenter)
    }

    func testNamedWalletSelectionPreservesAllAddressesAndExactlyOneCurrent() throws {
        let accounts = BackupSelectionFixture.accounts()
        let f = try BackupSelectionFixture(accounts: accounts)
        f.presenter.didTap(on: IndexPath(row: 2, section: 0))
        let selection = try XCTUnwrap(f.router.selections.first)
        XCTAssertEqual(selection.map { $0.account.address }, accounts.map(\.address))
        XCTAssertEqual(selection.map(\.current), [false, false, true])
    }

    func testUnnamedVisibleRowSelectsItsOwnBackupAddress() throws {
        let f = try BackupSelectionFixture(accounts: BackupSelectionFixture.accounts())
        let names = try XCTUnwrap(f.view.names.last)
        let row = try XCTUnwrap(names.firstIndex(of: "synthetic-unnamed"))
        f.presenter.didTap(on: IndexPath(row: row, section: 0))
        XCTAssertEqual(f.router.selections.first?.filter(\.current).map { $0.account.address }, ["synthetic-unnamed"])
    }

    func testNegativeRowCannotOpenAnUnselectedPasswordReview() throws {
        let f = try BackupSelectionFixture(accounts: BackupSelectionFixture.accounts())
        f.presenter.didTap(on: IndexPath(row: -1, section: 0))
        XCTAssertTrue(f.router.selections.isEmpty)
    }

    func testStaleRowPastCurrentListCannotOpenAnUnselectedPasswordReview() throws {
        let f = try BackupSelectionFixture(accounts: BackupSelectionFixture.accounts())
        f.presenter.didReceiveBackupAccounts(result: .success([OpenBackupAccount(name: "Replacement", address: "synthetic-replacement")]))
        f.presenter.didTap(on: IndexPath(row: 2, section: 0))
        XCTAssertTrue(f.router.selections.isEmpty)
    }

    func testAbsentAndEmptyBackupListsCannotNavigateToPasswordEntry() throws {
        let lists: [[OpenBackupAccount]?] = [nil, []]
        for accounts in lists {
            let f = try BackupSelectionFixture(accounts: accounts)
            f.presenter.didTap(on: IndexPath(row: 0, section: 0))
            XCTAssertTrue(f.router.selections.isEmpty)
        }
    }

    func testInitialAppearanceDoesNotDuplicateThePendingFetch() throws {
        let f = try BackupSelectionFixture(accounts: nil)
        XCTAssertEqual(f.input.fetches, 1)
        f.presenter.viewDidAppear()
        f.presenter.viewDidAppear()
        XCTAssertEqual(f.input.fetches, 1)
    }

    func testSuccessfulFetchStopsLoadingAndSubsequentAppearanceUsesCache() throws {
        let f = try BackupSelectionFixture(accounts: nil)
        f.presenter.didReceiveBackupAccounts(result: .success([OpenBackupAccount(name: "Fetched", address: "synthetic-fetched")]))
        XCTAssertEqual(f.view.names.last, ["Fetched"])
        XCTAssertEqual(f.view.stops, 1)
        let fetches = f.input.fetches
        f.presenter.viewDidAppear()
        XCTAssertEqual(f.input.fetches, fetches)
    }

    func testFailureOffersExplicitRetryAndDoesNotNavigate() throws {
        let f = try BackupSelectionFixture(accounts: nil)
        f.presenter.didReceiveBackupAccounts(result: .failure(NSError(domain: "synthetic-selection", code: 1)))
        XCTAssertEqual(f.view.stops, 1)
        XCTAssertTrue(f.router.selections.isEmpty)
        let alert = try XCTUnwrap(f.router.alerts.first)
        XCTAssertEqual(alert.title, R.string.localizable.noAccessToGoogle(preferredLanguages: ["en"]))
        XCTAssertEqual(alert.actions.count, 1)
        XCTAssertEqual(alert.actions[0].title, R.string.localizable.tryAgain(preferredLanguages: ["en"]))
        let prior = f.input.fetches
        alert.actions[0].handler?()
        XCTAssertEqual(f.input.fetches, prior + 1)
    }

    func testRetainedRetryActionDoesNotKeepDismissedPresenterAlive() throws {
        var f: BackupSelectionFixture? = try BackupSelectionFixture(accounts: nil)
        f?.presenter.didReceiveBackupAccounts(result: .failure(NSError(domain: "synthetic-selection", code: 1)))
        let action = try XCTUnwrap(f?.router.alerts.first?.actions.first)
        let input = try XCTUnwrap(f?.input)
        let prior = input.fetches
        weak var presenter = f?.presenter
        f = nil
        XCTAssertNil(presenter)
        action.handler?()
        XCTAssertEqual(input.fetches, prior)
    }

    func testBackAndCreateActionsPreserveTheirDistinctDestinations() throws {
        let f = try BackupSelectionFixture(accounts: [])
        f.presenter.didBackButtonTapped()
        f.presenter.didCreateNewAccountButtonTapped()
        XCTAssertEqual(f.router.dismissals, 1)
        XCTAssertEqual(f.router.creates, 1)
        XCTAssertTrue(f.router.selections.isEmpty)
    }

    func testActualDismissalDisconnectsCloudSessionWithoutImport() throws {
        let f = try BackupSelectionFixture(accounts: [])
        f.presenter.beingDismissed()
        XCTAssertEqual(f.input.disconnects, 1)
        XCTAssertTrue(f.router.selections.isEmpty)
    }
}
