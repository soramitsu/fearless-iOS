import XCTest
@testable import fearless

final class YourValidatorScreenStateTests: XCTestCase {
    func testLoadingAndAppearanceNotifyPresenterOncePerEvent() throws {
        let fixture = try YourValidatorScreenFixture()
        fixture.view.loadViewIfNeeded()
        fixture.view.viewWillAppear(false)
        XCTAssertEqual(fixture.presenter.loads, 1)
        XCTAssertEqual(fixture.presenter.appearances, 1)
        XCTAssertNotNil(fixture.view.title)
    }

    func testValidatorSectionsAndRowsMatchCurrentSnapshot() throws {
        let fixture = try YourValidatorScreenFixture()
        fixture.show([
            YourValidatorListSection(status: .stakeAllocated, validators: [.init(
                address: "a", name: nil, amount: nil, apy: nil, staked: nil,
                shouldHaveWarning: false, shouldHaveError: false
            )]),
            YourValidatorListSection(status: .pending, validators: [])
        ])
        XCTAssertEqual(fixture.view.numberOfSections(in: fixture.view.rootView.tableView), 2)
        XCTAssertEqual(fixture.view.tableView(fixture.view.rootView.tableView, numberOfRowsInSection: 0), 1)
        XCTAssertEqual(fixture.view.tableView(fixture.view.rootView.tableView, numberOfRowsInSection: 1), 0)
    }

    func testCellDisplaysCurrentValidatorAndRowSelectionUsesSameAddress() throws {
        let fixture = try YourValidatorScreenFixture(); fixture.showOne()
        let table = fixture.view.rootView.tableView
        let cell = try XCTUnwrap(fixture.view.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0))
            as? YourValidatorTableCell)
        XCTAssertEqual(cell.titleLabel.text, "ALICE")
        XCTAssertEqual(cell.detailsLabel.text, "3 PARA")
        fixture.view.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(fixture.presenter.selected.map(\.address), ["account-1"])
    }

    func testAllowedChangeButtonForwardsOneAction() throws {
        let fixture = try YourValidatorScreenFixture(); fixture.showOne()
        XCTAssertFalse(fixture.view.rootView.changeValidatorsButton.isHidden)
        fixture.view.rootView.changeValidatorsButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.changes, 1)
    }

    func testLoadingHidesStaleChangeButtonAndRejectsChangeAction() throws {
        let fixture = try YourValidatorScreenFixture(); fixture.showOne()
        fixture.view.reload(state: .loading)
        XCTAssertTrue(fixture.view.rootView.changeValidatorsButton.isHidden)
        fixture.view.actionChange()
        XCTAssertEqual(fixture.presenter.changes, 0)
        XCTAssertEqual(fixture.view.numberOfSections(in: fixture.view.rootView.tableView), 0)
    }

    func testErrorHidesStaleChangeButtonAndRejectsChangeAction() throws {
        let fixture = try YourValidatorScreenFixture(); fixture.showOne()
        fixture.view.reload(state: .error("Unable to fetch validators"))
        XCTAssertTrue(fixture.view.rootView.changeValidatorsButton.isHidden)
        fixture.view.actionChange()
        XCTAssertEqual(fixture.presenter.changes, 0)
    }

    func testReadOnlyValidatorStateDoesNotAllowChangeAction() throws {
        let fixture = try YourValidatorScreenFixture(); fixture.showOne(canSelect: false)
        XCTAssertTrue(fixture.view.rootView.changeValidatorsButton.isHidden)
        fixture.view.actionChange()
        XCTAssertEqual(fixture.presenter.changes, 0)
    }

    func testEmptyListShowsInvitationAndLoadedListClearsIt() throws {
        let fixture = try YourValidatorScreenFixture(); fixture.show([])
        XCTAssertFalse(fixture.view.rootView.emptyView.isHidden)
        fixture.showOne()
        XCTAssertTrue(fixture.view.rootView.emptyView.isHidden)
    }

    func testLoadingClearsPreviousEmptyListInvitation() throws {
        let fixture = try YourValidatorScreenFixture(); fixture.show([])
        fixture.view.reload(state: .loading)
        XCTAssertTrue(fixture.view.rootView.emptyView.isHidden)
    }

    func testErrorClearsPreviousEmptyListInvitation() throws {
        let fixture = try YourValidatorScreenFixture(); fixture.show([])
        fixture.view.reload(state: .error("Offline"))
        XCTAssertTrue(fixture.view.rootView.emptyView.isHidden)
    }

    func testErrorTextAndRetryReachPresenter() throws {
        let fixture = try YourValidatorScreenFixture()
        fixture.view.reload(state: .error("Offline"))
        XCTAssertTrue(fixture.view.shouldDisplayEmptyState)
        let errorView = try XCTUnwrap(fixture.view.viewForEmptyState as? ErrorStateView)
        XCTAssertEqual(errorView.errorDescriptionLabel.text, "Offline")
        fixture.view.didRetry(errorView: errorView)
        XCTAssertEqual(fixture.presenter.retries, 1)
        fixture.showOne()
        XCTAssertFalse(fixture.view.shouldDisplayEmptyState)
        XCTAssertNil(fixture.view.viewForEmptyState)
    }

    func testLoadingIgnoresStaleRowSelection() throws {
        let fixture = try YourValidatorScreenFixture(); fixture.showOne()
        fixture.view.reload(state: .loading)
        fixture.view.tableView(fixture.view.rootView.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(fixture.presenter.selected.isEmpty)
    }

    func testLocalizedLabelsExistOnFirstDisplay() throws {
        let fixture = try YourValidatorScreenFixture()
        XCTAssertFalse(fixture.view.rootView.changeValidatorsButton.imageWithTitleView?.title?.isEmpty ?? true)
    }
}
