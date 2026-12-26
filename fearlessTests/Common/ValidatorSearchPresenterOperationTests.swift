import Foundation
import XCTest
@testable import fearless

final class ValidatorSearchPresenterOperationTests: XCTestCase {
    func testClearingAfterCompletionWasQueuedRejectsDeliveryAndCancelsItsOwnedOperation() throws {
        let fixture = try ValidatorSearchPresenterFixture()
        fixture.request()
        try fixture.remote.complete(0, .success([fixture.remote.validators[3]]))
        fixture.query("")
        XCTAssertTrue(fixture.remote.factory.operations[0].isCancelled)
        fixture.remote.drainMain(self)
        XCTAssertNil(fixture.view.model)
        XCTAssertTrue(fixture.sourceAddresses().isEmpty)
        XCTAssertFalse(fixture.view.loading)
        XCTAssertEqual(fixture.view.stops, 1)
    }

    func testLocalizationCancelsAndReplacesPendingSearchForTheSameAddress() throws {
        let fixture = try ValidatorSearchPresenterFixture()
        fixture.view.loadViewIfNeeded()
        fixture.request()
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.remote.requests, [Data(repeating: 4, count: 32), Data(repeating: 4, count: 32)])
        XCTAssertTrue(fixture.remote.factory.operations[0].isCancelled)
        XCTAssertFalse(fixture.remote.factory.operations[1].isCancelled)
        try fixture.fail(URLError(.timedOut), in: self)
        XCTAssertTrue(fixture.view.loading)
        XCTAssertEqual(fixture.view.stops, 1)
        try fixture.receive(3, request: 1, in: self)
        XCTAssertEqual(fixture.shown(), [fixture.addresses[3]])
        XCTAssertFalse(fixture.view.loading)
        XCTAssertEqual(fixture.view.stops, 2)
    }

    func testInteractorsExplicitCancellationReachesTheOwnedRelayOperation() throws {
        let fixture = try ValidatorSearchPresenterFixture()
        fixture.request()
        fixture.presenter.interactor.cancelSearch()
        XCTAssertTrue(fixture.remote.factory.operations[0].isCancelled)
        let reloads = fixture.view.reloads
        let stops = fixture.view.stops
        try fixture.receive(3, in: self)
        XCTAssertEqual(fixture.view.reloads, reloads)
        XCTAssertEqual(fixture.view.stops, stops)
        XCTAssertTrue(fixture.sourceAddresses().isEmpty)
    }

    func testReleasingPresenterCancelsPendingWorkEvenWhenInteractorIsRetained() throws {
        var fixture: ValidatorSearchPresenterFixture? = try ValidatorSearchPresenterFixture()
        weak var presenter = fixture?.presenter
        let state = try XCTUnwrap(fixture?.state)
        let interactor = try XCTUnwrap(fixture?.presenter.interactor)
        let remote = try XCTUnwrap(fixture?.remote)
        let view = try XCTUnwrap(fixture?.view)
        fixture?.request()
        let reloads = view.reloads
        fixture = nil
        XCTAssertNil(presenter)
        XCTAssertNil(state.stateListener)
        XCTAssertTrue(remote.factory.operations[0].isCancelled)
        try remote.complete(0, .success([remote.validators[3]]))
        remote.drainMain(self)
        XCTAssertEqual(view.reloads, reloads)
        XCTAssertNil(view.model)
        withExtendedLifetime(interactor) {}
    }

    func testBothStatesReleaseTheirPresenterWhileTheStateRemainsOwned() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            var fixture: ValidatorSearchPresenterFixture? = try ValidatorSearchPresenterFixture(mode)
            weak var presenter = fixture?.presenter
            let state = try XCTUnwrap(fixture?.state)
            fixture?.query("alice")
            XCTAssertNotNil(state.stateListener)
            fixture = nil
            XCTAssertNil(presenter)
            XCTAssertNil(state.stateListener)
            XCTAssertEqual(state.searchString, "alice")
        }
    }

    func testClearedRequestCannotEraseTheResultOfARetryForTheSameAddress() throws {
        let fixture = try ValidatorSearchPresenterFixture()
        fixture.request()
        fixture.query("")
        fixture.request()
        try fixture.receive(3, request: 1, in: self)
        let resets = fixture.view.resets
        try fixture.fail(URLError(.networkConnectionLost), in: self)
        XCTAssertEqual(fixture.shown(), [fixture.addresses[3]])
        XCTAssertEqual(fixture.view.resets, resets)
        fixture.presenter.changeValidatorSelection(at: 0)
        fixture.presenter.applyChanges()
        XCTAssertEqual(fixture.delegate.applied, [[fixture.addresses[3]]])
    }
}
