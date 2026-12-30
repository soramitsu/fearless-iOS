import Foundation
import XCTest
@testable import fearless

final class LocalBiometryContractTests: PinAuthTestCase {
    func testMissingOptInDoesNotStartAvailableBiometry() {
        let fixture = PinLocalFixture(.touchId)
        onMain { fixture.interactor.startAuth(with: fixture.output) }
        XCTAssertTrue(fixture.biometry.requests.isEmpty)
        XCTAssertFalse(fixture.interactor.allowManualBiometryAuth)
        XCTAssertTrue(fixture.interactor.state == .waitingPincode)
    }

    func testDisabledBiometryFallsBackToPinEvenWhenFaceIdIsAvailable() {
        let fixture = PinLocalFixture(.faceId, enabled: false)
        onMain { fixture.interactor.startAuth(with: fixture.output) }
        XCTAssertTrue(fixture.biometry.requests.isEmpty)
        XCTAssertFalse(fixture.interactor.allowManualBiometryAuth)
        XCTAssertTrue(fixture.interactor.state == .waitingPincode)
        XCTAssertEqual(fixture.output.authenticated, 0)
    }

    func testUnavailableBiometryFallsBackDespiteAnEnabledPreference() {
        let fixture = PinLocalFixture(.none, enabled: true)
        onMain { fixture.interactor.startAuth(with: fixture.output) }
        XCTAssertTrue(fixture.biometry.requests.isEmpty)
        XCTAssertFalse(fixture.interactor.allowManualBiometryAuth)
        XCTAssertTrue(fixture.interactor.state == .waitingPincode)
    }

    func testEnabledTouchAndFaceIdUseTheLocalizedAuthenticationReason() throws {
        for type in [AvailableBiometryType.touchId, .faceId] {
            let fixture = PinLocalFixture(type, enabled: true)
            onMain { fixture.interactor.startAuth(with: fixture.output) }
            XCTAssertTrue(fixture.interactor.allowManualBiometryAuth)
            XCTAssertTrue(fixture.interactor.availableBiometryType == type)
            let request = try XCTUnwrap(fixture.biometry.requests.first)
            XCTAssertEqual(request.reason, R.string.localizable.askBiometryReason(preferredLanguages: ["en"]))
            XCTAssertTrue(fixture.secrets.loads.isEmpty)
            XCTAssertTrue(fixture.interactor.state == .checkingBiometry)
        }
    }

    func testSuccessfulBiometryAuthenticatesWithoutReadingThePin() throws {
        let fixture = PinLocalFixture(.faceId, enabled: true)
        let done = expectation(description: "Biometry authenticated"); fixture.output.onAuth = { done.fulfill() }
        onMain { fixture.interactor.startAuth(with: fixture.output) }
        delivered(try fixture.biometry.finish(true)); delivered(done)
        XCTAssertEqual(fixture.output.authenticated, 1)
        XCTAssertEqual(fixture.output.wrong, 0)
        XCTAssertTrue(fixture.secrets.loads.isEmpty)
        XCTAssertTrue(fixture.interactor.state == .completed)
    }

    func testRejectedBiometryFallsBackToAWorkingPinAttempt() throws {
        let fixture = PinLocalFixture(.touchId, enabled: true)
        onMain { fixture.interactor.startAuth(with: fixture.output) }
        delivered(try fixture.biometry.finish(false))
        XCTAssertTrue(fixture.interactor.state == .waitingPincode)
        XCTAssertEqual(fixture.output.wrong, 0)
        XCTAssertEqual(fixture.output.authenticated, 0)
        let done = expectation(description: "PIN fallback authenticated"); fixture.output.onAuth = { done.fulfill() }
        onMain { fixture.interactor.process(pin: "123456") }
        delivered(try fixture.secrets.finishLoad("123456")); delivered(done)
        XCTAssertEqual(fixture.output.authenticated, 1)
    }

    func testStartingAgainWhileBiometryIsPendingDoesNotPromptTwice() {
        let fixture = PinLocalFixture(.faceId, enabled: true)
        onMain { fixture.interactor.startAuth(with: fixture.output); fixture.interactor.startAuth(with: fixture.output)
        }
        XCTAssertEqual(fixture.biometry.requests.count, 1)
        XCTAssertTrue(fixture.interactor.state == .checkingBiometry)
    }

    func testRejectedBiometryCanBeExplicitlyRetried() throws {
        let fixture = PinLocalFixture(.touchId, enabled: true)
        onMain { fixture.interactor.startAuth(with: fixture.output) }
        delivered(try fixture.biometry.finish(false))
        onMain { fixture.interactor.startAuth(with: fixture.output) }
        XCTAssertEqual(fixture.biometry.requests.count, 2)
        let done = expectation(description: "Biometry retry authenticated"); fixture.output.onAuth = { done.fulfill() }
        delivered(try fixture.biometry.finish(true, at: 1)); delivered(done)
        XCTAssertEqual(fixture.output.authenticated, 1)
    }

    func testPinAttemptSupersedesAPendingSuccessfulBiometryReply() throws {
        let fixture = PinLocalFixture(.faceId, enabled: true)
        onMain { fixture.interactor.startAuth(with: fixture.output); fixture.interactor.process(pin: "111111") }
        delivered(try fixture.biometry.finish(true))
        XCTAssertEqual(fixture.output.authenticated, 0)
        XCTAssertTrue(fixture.interactor.state == .checkingPincode)
        let wrong = expectation(description: "Newer PIN attempt rejected"); fixture.output.onWrong = { wrong.fulfill() }
        delivered(try fixture.secrets.finishLoad("123456")); delivered(wrong)
        XCTAssertTrue(fixture.interactor.state == .waitingPincode)
        XCTAssertEqual(fixture.output.authenticated, 0)
    }

    func testLateBiometryFailureCannotUndoSuccessfulPinAuthentication() throws {
        let fixture = PinLocalFixture(.touchId, enabled: true)
        let done = expectation(description: "PIN authenticated"); fixture.output.onAuth = { done.fulfill() }
        onMain { fixture.interactor.startAuth(with: fixture.output); fixture.interactor.process(pin: "123456") }
        delivered(try fixture.secrets.finishLoad("123456")); delivered(done)
        delivered(try fixture.biometry.finish(false))
        XCTAssertTrue(fixture.interactor.state == .completed)
        XCTAssertEqual(fixture.output.authenticated, 1)
        XCTAssertEqual(fixture.output.wrong, 0)
    }
}
