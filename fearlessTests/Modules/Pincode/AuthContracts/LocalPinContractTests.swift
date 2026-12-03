import Foundation
import XCTest
@testable import fearless

final class LocalPinContractTests: PinAuthTestCase {
    func testMatchingPinCompletesAuthenticationAndClearsTheInput() throws {
        let fixture = PinLocalFixture(); let done = expectation(description: "Authenticated")
        fixture.output.onAuth = { done.fulfill() }
        onMain { fixture.interactor.startAuth(with: fixture.output); fixture.interactor.process(pin: "123456") }
        XCTAssertEqual(fixture.secrets.loads.map(\.tag), [KeystoreTag.pincode.rawValue])
        XCTAssertEqual(fixture.output.authenticated, 0)
        delivered(try fixture.secrets.finishLoad("123456")); delivered(done)
        XCTAssertTrue(fixture.interactor.state == .completed)
        XCTAssertNil(fixture.interactor.pincode)
        XCTAssertEqual(fixture.output.wrong, 0)
        XCTAssertEqual(fixture.output.authenticated, 1)
    }

    func testWrongPinReturnsToWaitingAndClearsTheInput() throws {
        let fixture = PinLocalFixture(); let wrong = expectation(description: "Wrong PIN")
        fixture.output.onWrong = { wrong.fulfill() }
        onMain { fixture.interactor.startAuth(with: fixture.output); fixture.interactor.process(pin: "123456") }
        delivered(try fixture.secrets.finishLoad("654321")); delivered(wrong)
        XCTAssertTrue(fixture.interactor.state == .waitingPincode)
        XCTAssertNil(fixture.interactor.pincode)
        XCTAssertEqual(fixture.output.authenticated, 0)
        XCTAssertEqual(fixture.output.wrong, 1)
    }

    func testMissingStoredPinCannotAuthenticateAnEnteredPin() throws {
        let fixture = PinLocalFixture(); let wrong = expectation(description: "Missing stored PIN rejected")
        fixture.output.onWrong = { wrong.fulfill() }
        onMain { fixture.interactor.startAuth(with: fixture.output); fixture.interactor.process(pin: "123456") }
        delivered(try fixture.secrets.finishLoad(nil)); delivered(wrong)
        XCTAssertEqual(fixture.output.authenticated, 0)
        XCTAssertTrue(fixture.interactor.state == .waitingPincode)
        XCTAssertNil(fixture.interactor.pincode)
    }

    func testNonUtf8SecretCannotBeAcceptedAsAPin() throws {
        let fixture = PinLocalFixture(); let wrong = expectation(description: "Invalid secret rejected")
        fixture.output.onWrong = { wrong.fulfill() }
        onMain { fixture.interactor.startAuth(with: fixture.output); fixture.interactor.process(pin: "123456") }
        delivered(try fixture.secrets.finishLoad(Data([0xFF]))); delivered(wrong)
        XCTAssertEqual(fixture.output.authenticated, 0)
        XCTAssertNil(fixture.interactor.pincode)
    }

    func testInputWhileCheckingCannotReplaceTheInFlightAttempt() throws {
        let fixture = PinLocalFixture(); let done = expectation(description: "First attempt authenticated")
        fixture.output.onAuth = { done.fulfill() }
        onMain {
            fixture.interactor.startAuth(with: fixture.output)
            fixture.interactor.process(pin: "123456"); fixture.interactor.process(pin: "654321")
        }
        XCTAssertEqual(fixture.secrets.loads.count, 1)
        XCTAssertEqual(fixture.interactor.pincode, "123456")
        delivered(try fixture.secrets.finishLoad("123456")); delivered(done)
        XCTAssertEqual(fixture.output.authenticated, 1)
    }

    func testWrongAttemptCanRetryWithAFreshSecretRead() throws {
        let fixture = PinLocalFixture(); let wrong = expectation(description: "First attempt rejected")
        fixture.output.onWrong = { wrong.fulfill() }
        onMain { fixture.interactor.startAuth(with: fixture.output); fixture.interactor.process(pin: "111111") }
        delivered(try fixture.secrets.finishLoad("123456")); delivered(wrong)
        let done = expectation(description: "Retry authenticated"); fixture.output.onAuth = { done.fulfill() }
        onMain { fixture.interactor.process(pin: "123456") }
        XCTAssertEqual(fixture.secrets.loads.count, 2)
        delivered(try fixture.secrets.finishLoad("123456", at: 1)); delivered(done)
        XCTAssertEqual(fixture.output.wrong, 1)
        XCTAssertEqual(fixture.output.authenticated, 1)
    }

    func testCompletedAuthenticationCannotStartAnotherAttempt() throws {
        let fixture = PinLocalFixture(); let done = expectation(description: "Authenticated")
        fixture.output.onAuth = { done.fulfill() }
        onMain { fixture.interactor.startAuth(with: fixture.output); fixture.interactor.process(pin: "123456") }
        delivered(try fixture.secrets.finishLoad("123456")); delivered(done)
        onMain { fixture.interactor.process(pin: "654321"); fixture.interactor.startAuth(with: fixture.output) }
        XCTAssertEqual(fixture.secrets.loads.count, 1)
        XCTAssertEqual(fixture.output.authenticated, 1)
        XCTAssertTrue(fixture.biometry.requests.isEmpty)
    }

    func testRapidBiometryFallbackReportsEachCapturedStateInOrder() {
        let fixture = PinLocalFixture()
        let states = expectation(description: "Both state transitions"); states.expectedFulfillmentCount = 2
        fixture.output.onLocalState = { states.fulfill() }
        onMain { fixture.interactor.startAuth(with: fixture.output) }
        delivered(states)
        XCTAssertEqual(fixture.output.localStateNames, ["checkingBiometry", "waitingPincode"])
        XCTAssertEqual(fixture.output.authenticated, 0)
    }
}
