import Foundation
import XCTest
@testable import fearless

final class ValidatorSearchPresenterOwnershipTests: XCTestCase {
    func testLocalizationBeforeViewLoadDoesNotStartOrRepeatSearch() throws {
        let fixture = try ValidatorSearchPresenterFixture()
        fixture.query("alice")
        let reloads = fixture.view.reloads
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.view.reloads, reloads)
        XCTAssertTrue(fixture.remote.requests.isEmpty)
    }

    func testLocalizationAfterViewLoadRefreshesTheCurrentNameQuery() throws {
        let fixture = try ValidatorSearchPresenterFixture()
        fixture.query("alice")
        fixture.view.loadViewIfNeeded()
        let reloads = fixture.view.reloads
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.view.reloads, reloads + 1)
        XCTAssertEqual(fixture.shown(), [fixture.addresses[0]])
    }

    func testRemoteFailureTerminatesTheLoadingIndicator() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request()
        try fixture.fail(URLError(.timedOut), in: self)
        XCTAssertNil(fixture.view.model)
        XCTAssertFalse(fixture.view.loading)
    }

    func testClearingAnActiveRequestStopsLoadingAndLateReplyCannotRepopulateTheView() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request()
        fixture.query("")
        XCTAssertFalse(fixture.view.loading)
        try fixture.receive(3, in: self)
        XCTAssertNil(fixture.view.model)
        XCTAssertEqual(fixture.state.searchString, "")
    }

    func testOldRemoteReplyCannotChangeTheValidatorBehindNewLocalResults() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request()
        fixture.query("alice")
        XCTAssertEqual(fixture.shown(), [fixture.addresses[0]])
        try fixture.receive(3, in: self)
        fixture.presenter.didSelectValidator(at: 0)
        XCTAssertEqual(
            fixture.router.infos.map { ValidatorPresenterPayload.address($0.flow) },
            [fixture.addresses[0]]
        )
        XCTAssertEqual(fixture.shown(), [fixture.addresses[0]])
    }

    func testOldRemoteReplyCannotSelectAnotherAddressBehindNewLocalResults() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request()
        fixture.query("alice")
        try fixture.receive(3, in: self)
        fixture.presenter.changeValidatorSelection(at: 0)
        fixture.presenter.applyChanges()
        XCTAssertEqual(fixture.delegate.applied, [[fixture.addresses[0]]])
    }

    func testOlderReplyCannotFinishANewerRemoteAddressRequest() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request(3)
        fixture.request(4)
        XCTAssertTrue(fixture.remote.factory.operations[0].isCancelled)
        XCTAssertFalse(fixture.remote.factory.operations[1].isCancelled)
        try fixture.receive(3, in: self)
        XCTAssertFalse(fixture.shown().contains(fixture.addresses[3]))
        XCTAssertTrue(fixture.view.loading)
        try fixture.receive(4, request: 1, in: self)
        XCTAssertEqual(fixture.shown(), [fixture.addresses[4]])
        XCTAssertFalse(fixture.view.loading)
    }

    func testOlderErrorCannotEraseTheNewerLocalResult() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request()
        fixture.query("alice")
        try fixture.fail(URLError(.notConnectedToInternet), in: self)
        XCTAssertEqual(fixture.shown(), [fixture.addresses[0]])
        XCTAssertFalse(fixture.view.loading)
    }

    func testNextNameSearchRecoversAfterARemoteMiss() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.request()
            if mode == .relay {
                try fixture.receive(nil, in: self)
            }
            fixture.query("charlie")
            XCTAssertEqual(fixture.shown(), [fixture.addresses[2]])
            XCTAssertFalse(fixture.view.loading)
        }
    }

    func testDetachedViewReceivesNoUpdatesAndReattachedViewCanSearchAgain() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.presenter.view = nil
            let reloads = fixture.view.reloads
            fixture.query("alice")
            XCTAssertEqual(fixture.view.reloads, reloads)
            fixture.presenter.view = fixture.view
            fixture.query("charlie")
            XCTAssertEqual(fixture.shown(), [fixture.addresses[2]])
        }
    }
}
