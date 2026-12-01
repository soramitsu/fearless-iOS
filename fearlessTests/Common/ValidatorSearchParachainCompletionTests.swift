import XCTest
@testable import fearless

final class ValidatorSearchParachainCompletionTests: XCTestCase {
    func testUnknownAddressCompletesWithAnEmptyModelWithoutSchedulingAnOperation() throws {
        let fixture = try ValidatorSearchPresenterFixture(.parachain)
        fixture.request()
        XCTAssertEqual(fixture.state.searchString, fixture.addresses[3])
        XCTAssertTrue(try fixture.model().cellViewModels.isEmpty)
        XCTAssertNil(try fixture.model().headerViewModel)
        XCTAssertTrue(fixture.remote.requests.isEmpty)
        XCTAssertTrue(fixture.remote.manager.batches.isEmpty)
        XCTAssertEqual(fixture.view.starts, 1)
        XCTAssertEqual(fixture.view.stops, 1)
        XCTAssertFalse(fixture.view.loading)
    }

    func testUnknownAddressReplacesLocalRowsAndCannotRouteOrSelectThePreviousRow() throws {
        let fixture = try ValidatorSearchPresenterFixture(.parachain)
        fixture.query("alice")
        XCTAssertEqual(fixture.shown(), [fixture.addresses[0]])
        fixture.request()
        XCTAssertTrue(fixture.shown().isEmpty)
        XCTAssertTrue(fixture.sourceAddresses().isEmpty)
        fixture.presenter.didSelectValidator(at: 0)
        fixture.presenter.changeValidatorSelection(at: 0)
        fixture.presenter.applyChanges()
        XCTAssertTrue(fixture.router.infos.isEmpty)
        XCTAssertEqual(fixture.delegate.applied, [[]])
        XCTAssertFalse(fixture.view.loading)
    }

    func testRepeatedUnknownAddressesEachCompleteAndLeaveNoPendingSearch() throws {
        let fixture = try ValidatorSearchPresenterFixture(.parachain)
        fixture.request(3)
        fixture.request(4)
        XCTAssertEqual(fixture.state.searchString, fixture.addresses[4])
        XCTAssertTrue(try fixture.model().cellViewModels.isEmpty)
        XCTAssertEqual(fixture.view.starts, 2)
        XCTAssertEqual(fixture.view.stops, 2)
        XCTAssertFalse(fixture.view.loading)
        XCTAssertTrue(fixture.remote.manager.batches.isEmpty)
        fixture.query("")
        XCTAssertNil(fixture.view.model)
        XCTAssertEqual(fixture.view.stops, 2)
    }

    func testUnknownAddressPreservesAnUnappliedLocalSelection() throws {
        let fixture = try ValidatorSearchPresenterFixture(.parachain)
        fixture.query("alice")
        fixture.presenter.changeValidatorSelection(at: 0)
        fixture.request()
        XCTAssertTrue(fixture.shown().isEmpty)
        fixture.presenter.applyChanges()
        XCTAssertEqual(fixture.delegate.applied, [[fixture.addresses[0]]])
        XCTAssertEqual(fixture.router.events, ["apply", "close"])
        XCTAssertTrue(fixture.remote.requests.isEmpty)
    }
}
