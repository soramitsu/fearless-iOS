import Foundation
import XCTest
@testable import fearless

final class ScreenAuthContractTests: PinAuthTestCase {
    func testCorrectPinCompletesAuthorizationExactlyOnceOnMain() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = ScreenAuthorizationPresenter(wireframe: route, interactor: fixture.interactor)
        let done = expectation(description: "Screen authorized"); route.onResult = { _ in done.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "123456") }
        XCTAssertTrue(route.results.isEmpty)
        delivered(try fixture.secrets.finishLoad("123456")); delivered(done)
        XCTAssertEqual(route.results, [true])
        XCTAssertEqual(route.mainThreadFlags, [true])
    }

    func testWrongPinKeepsAuthorizationOpenForASuccessfulRetry() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = ScreenAuthorizationPresenter(wireframe: route, interactor: fixture.interactor)
        let wrong = expectation(description: "View reports wrong PIN"); view.onWrong = { wrong.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "111111") }
        delivered(try fixture.secrets.finishLoad("123456")); delivered(wrong)
        XCTAssertTrue(route.results.isEmpty)
        let done = expectation(description: "Retry authorized"); route.onResult = { _ in done.fulfill() }
        onMain { presenter.submit(pin: "123456") }
        delivered(try fixture.secrets.finishLoad("123456", at: 1)); delivered(done)
        XCTAssertEqual(route.results, [true])
        XCTAssertEqual(view.wrong, 1)
    }

    func testCancellationCannotBeFollowedByDelayedBiometrySuccess() throws {
        let fixture = PinLocalFixture(.faceId, enabled: true); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = ScreenAuthorizationPresenter(wireframe: route, interactor: fixture.interactor)
        let late = forbidden("Cancelled screen must not subsequently authorize")
        route.onResult = { if $0 { late.fulfill() } }
        onMain { presenter.didLoad(view: view); presenter.cancel() }
        XCTAssertEqual(route.results, [false])
        XCTAssertEqual(fixture.biometry.requests.count, 1)
        delivered(try fixture.biometry.finish(true)); absent(late)
        XCTAssertEqual(route.results, [false])
    }

    func testCancellationCannotBeFollowedByDelayedPinSuccess() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = ScreenAuthorizationPresenter(wireframe: route, interactor: fixture.interactor)
        let late = forbidden("Cancelled PIN check must not authorize")
        route.onResult = { if $0 { late.fulfill() } }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "123456"); presenter.cancel() }
        XCTAssertEqual(route.results, [false])
        delivered(try fixture.secrets.finishLoad("123456")); absent(late)
        XCTAssertEqual(route.results, [false])
    }

    func testRepeatedCancellationEmitsOnlyOneTerminalResult() {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = ScreenAuthorizationPresenter(wireframe: route, interactor: fixture.interactor)
        onMain { presenter.didLoad(view: view); presenter.cancel(); presenter.cancel() }
        XCTAssertEqual(route.results, [false])
        XCTAssertTrue(fixture.secrets.loads.isEmpty)
    }

    func testCompletedAuthorizationCannotLaterEmitCancellation() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = ScreenAuthorizationPresenter(wireframe: route, interactor: fixture.interactor)
        let done = expectation(description: "Screen authorized"); route.onResult = { _ in done.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "123456") }
        delivered(try fixture.secrets.finishLoad("123456")); delivered(done)
        route.onResult = nil
        onMain { presenter.cancel() }
        XCTAssertEqual(route.results, [true])
    }
}

final class ScreenAuthTerminalContractTests: PinAuthTestCase {
    func testUnexpectedFailureOwnsTheResultDespiteLaterSuccessAndCancellation() {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = ScreenAuthorizationPresenter(wireframe: route, interactor: fixture.interactor)
        onMain {
            presenter.didLoad(view: view)
            presenter.didUnexpectedFail()
            presenter.didCompleteAuth()
        }
        drainMain()
        onMain { presenter.cancel() }
        XCTAssertEqual(route.results, [false])
        XCTAssertEqual(route.mainThreadFlags, [true])
    }

    func testAuthorizationClaimsTheResultBeforeAReentrantCancellation() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = ScreenAuthorizationPresenter(wireframe: route, interactor: fixture.interactor)
        let done = expectation(description: "Authorized route returned")
        route.onResult = { result in
            if result {
                presenter.cancel()
                done.fulfill()
            }
        }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "123456") }
        delivered(try fixture.secrets.finishLoad("123456"))
        delivered(done)
        route.onResult = nil
        XCTAssertEqual(route.results, [true])
        XCTAssertEqual(route.mainThreadFlags, [true])
    }

    func testCancellationStopsNewAttemptsAndDiscardsQueuedWrongPinDelivery() throws {
        let fixture = PinLocalFixture(.faceId, enabled: true)
        let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = ScreenAuthorizationPresenter(wireframe: route, interactor: fixture.interactor)
        onMain { presenter.didLoad(view: view) }
        delivered(try fixture.biometry.finish(false))
        onMain {
            presenter.didEnterWrongPincode()
            presenter.cancel()
            presenter.activateBiometricAuth()
            presenter.submit(pin: "123456")
            presenter.didLoad(view: view)
        }
        drainMain()
        XCTAssertEqual(route.results, [false])
        XCTAssertEqual(route.mainThreadFlags, [true])
        XCTAssertEqual(fixture.biometry.requests.count, 1)
        XCTAssertTrue(fixture.secrets.loads.isEmpty)
        XCTAssertEqual(view.accessory.count, 1)
        XCTAssertEqual(view.wrong, 0)
    }
}
