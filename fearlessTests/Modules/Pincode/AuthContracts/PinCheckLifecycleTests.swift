import Foundation
import XCTest
@testable import fearless

final class PinCheckLifecycleTests: PinAuthTestCase {
    func testPinCheckNotifiesItsModuleOnlyAfterMatchingTheStoredPin() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = CheckPincodePresenter(interactor: fixture.interactor, moduleOutput: route)
        let done = expectation(description: "PIN checked"); route.onCheck = { done.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "123456") }
        XCTAssertEqual(route.checks, 0)
        delivered(try fixture.secrets.finishLoad("123456")); delivered(done)
        XCTAssertEqual(route.checks, 1)
        XCTAssertEqual(route.closes, 0)
        XCTAssertEqual(route.mainThreadFlags, [true])
    }

    func testPinCheckWrongInputDoesNotCloseOrCompleteItsModule() throws {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = CheckPincodePresenter(interactor: fixture.interactor, moduleOutput: route)
        let wrong = expectation(description: "PIN view rejected input"); view.onWrong = { wrong.fulfill() }
        onMain { presenter.didLoad(view: view); presenter.submit(pin: "111111") }
        delivered(try fixture.secrets.finishLoad("123456")); delivered(wrong)
        XCTAssertEqual(view.wrong, 1)
        XCTAssertEqual(route.checks, 0)
        XCTAssertEqual(route.closes, 0)
    }

    func testPinCheckCancelPassesItsExactViewToTheModule() {
        let fixture = PinLocalFixture(); let route = PinRouteProbe(); let view = PinViewProbe()
        let presenter = CheckPincodePresenter(interactor: fixture.interactor, moduleOutput: route)
        onMain { presenter.didLoad(view: view); presenter.cancel() }
        XCTAssertEqual(route.closes, 1)
        XCTAssertTrue(route.lastView === view)
        XCTAssertEqual(route.checks, 0)
    }

    func testLocalPresenterDoesNotRetainItsAttachedView() {
        let fixture = PinLocalFixture(); let route = PinRouteProbe()
        let presenter = LocalAuthPresenter(wireframe: route, interactor: fixture.interactor)
        var view: PinViewProbe? = PinViewProbe()
        weak var released = view
        onMain { if let view { presenter.didLoad(view: view) } }
        drainMain(); view = nil
        XCTAssertNil(released)
        XCTAssertEqual(route.mainCount, 0)
    }

    func testSecretCallbackDoesNotRetainAReleasedLocalInteractor() throws {
        let secrets = PinSecretProbe(); let fixture = PinLocalFixture(); let output = PinAuthOutput()
        var interactor: LocalAuthInteractor? = LocalAuthInteractor(
            secretManager: secrets, settingsManager: fixture.settings,
            biometryAuth: fixture.biometry, locale: Locale(identifier: "en")
        )
        weak var released = interactor
        onMain { interactor?.startAuth(with: output); interactor?.process(pin: "123456") }
        drainMain(); interactor = nil
        XCTAssertNil(released)
        delivered(try secrets.finishLoad("123456")); drainMain()
        XCTAssertEqual(output.authenticated, 0)
        XCTAssertEqual(output.wrong, 0)
    }
}
