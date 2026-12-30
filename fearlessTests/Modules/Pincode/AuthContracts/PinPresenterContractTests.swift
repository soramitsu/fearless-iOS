import Foundation
import XCTest
@testable import fearless

final class PinPresenterContractTests: PinAuthTestCase {
    func testSetupPresenterRoutesOnlyAfterThePinWasPersisted() throws {
        let fixture = PinSetupFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = PinSetupPresenter(interactor: fixture.interactor, wireframe: route)
        fixture.interactor.presenter = presenter
        let routed = expectation(description: "Setup routed to main"); route.onMain = { routed.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "123456") }
        XCTAssertFalse(try XCTUnwrap(view.accessory.first).0)
        XCTAssertTrue(try XCTUnwrap(view.accessory.first).1 == .none)
        XCTAssertEqual(route.mainCount, 0)
        delivered(try fixture.secrets.finishSave(true)); delivered(routed); drainMain()
        XCTAssertEqual(route.mainCount, 1)
        XCTAssertTrue(route.lastView === view)
        XCTAssertEqual(route.mainThreadFlags, [true])
        XCTAssertGreaterThanOrEqual(view.starts, 1)
    }

    func testSetupPresenterDoesNotNavigateAfterFailedPersistence() throws {
        let fixture = PinSetupFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = PinSetupPresenter(interactor: fixture.interactor, wireframe: route)
        fixture.interactor.presenter = presenter
        let routed = forbidden("Failed persistence must not open the wallet"); route.onMain = { routed.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "123456") }
        delivered(try fixture.secrets.finishSave(false)); absent(routed)
        XCTAssertEqual(route.mainCount, 0)
    }

    func testSetupPresenterForwardsTouchIdDecisionFromItsActualView() throws {
        let fixture = PinSetupFixture(.touchId); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = PinSetupPresenter(interactor: fixture.interactor, wireframe: route)
        fixture.interactor.presenter = presenter
        let requested = expectation(description: "View requested opt-in"); view.onDecision = { requested.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "123456") }; delivered(requested)
        let request = try XCTUnwrap(view.decisions.first)
        XCTAssertTrue(request.0 == .touchId)
        XCTAssertTrue(fixture.secrets.saves.isEmpty)
        onMain { request.1(false) }
        XCTAssertNil(fixture.settings.biometryEnabled)
        delivered(try fixture.secrets.finishSave(true))
        XCTAssertEqual(fixture.settings.biometryEnabled, false)
        XCTAssertEqual(fixture.secrets.saves.map(\.value), ["123456"])
    }

    func testLocalPresenterShowsMainOnTheMainQueueAfterSuccessfulPin() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = LocalAuthPresenter(wireframe: route, interactor: fixture.interactor)
        let routed = expectation(description: "Authenticated route"); route.onMain = { routed.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "123456") }
        XCTAssertEqual(route.mainCount, 0)
        delivered(try fixture.secrets.finishLoad("123456")); delivered(routed)
        XCTAssertEqual(route.mainCount, 1)
        XCTAssertTrue(route.lastView === view)
        XCTAssertEqual(route.mainThreadFlags, [true])
        XCTAssertEqual(route.signupCount, 0)
    }

    func testLocalPresenterStopsLoadingAndReportsWrongPinWithoutNavigation() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = LocalAuthPresenter(wireframe: route, interactor: fixture.interactor)
        let wrong = expectation(description: "View rejected PIN"); view.onWrong = { wrong.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "111111") }
        delivered(try fixture.secrets.finishLoad("123456")); delivered(wrong)
        XCTAssertEqual(view.stops, 1)
        XCTAssertEqual(view.wrong, 1)
        XCTAssertEqual(route.mainCount, 0)
    }

    func testLocalPresenterReflectsBiometryOptInAndCanRetryIt() throws {
        let fixture = PinLocalFixture(.faceId, enabled: true); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = LocalAuthPresenter(wireframe: route, interactor: fixture.interactor)
        onMain { presenter.didLoad(view: view) }
        XCTAssertTrue(try XCTUnwrap(view.accessory.first).0)
        XCTAssertTrue(try XCTUnwrap(view.accessory.first).1 == .faceId)
        delivered(try fixture.biometry.finish(false))
        onMain { presenter.activateBiometricAuth() }
        XCTAssertEqual(fixture.biometry.requests.count, 2)
        XCTAssertEqual(route.mainCount, 0)
    }

    func testLocalUnexpectedFailureRoutesSignupOnTheMainQueue() {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = LocalAuthPresenter(wireframe: route, interactor: fixture.interactor)
        onMain { presenter.didLoad(view: view); presenter.didUnexpectedFail() }; drainMain()
        XCTAssertEqual(route.signupCount, 1)
        XCTAssertEqual(route.mainCount, 0)
        XCTAssertTrue(route.lastView === view)
        XCTAssertEqual(route.mainThreadFlags, [true])
    }

    func testReleasedLocalPresenterCannotRouteAHeldAuthenticationReply() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        var presenter: LocalAuthPresenter? = LocalAuthPresenter(wireframe: route, interactor: fixture.interactor)
        weak var released = presenter
        onMain { presenter?.didLoad(view: view); presenter?.submit(pin: "123456") }
        drainMain(); presenter = nil
        XCTAssertNil(released)
        delivered(try fixture.secrets.finishLoad("123456")); drainMain()
        XCTAssertEqual(route.mainCount, 0)
    }
}
