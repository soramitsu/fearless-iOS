import Foundation
import XCTest
@testable import fearless

final class PinSetupContractTests: PinAuthTestCase {
    func testNoBiometryStoresTheExactPinOnlyAfterSubmission() throws {
        let fixture = PinSetupFixture()
        XCTAssertTrue(fixture.secrets.saves.isEmpty)
        onMain { fixture.interactor.process(pin: "123456") }
        let save = try XCTUnwrap(fixture.secrets.saves.first)
        XCTAssertEqual(save.value, "123456")
        XCTAssertEqual(save.tag, KeystoreTag.pincode.rawValue)
        XCTAssertEqual(save.queue.label, DispatchQueue.main.label)
        XCTAssertTrue(fixture.biometry.requests.isEmpty)
        XCTAssertEqual(fixture.output.saved, 0)
        XCTAssertTrue(fixture.interactor.state == .submitingPincode)
        XCTAssertNil(fixture.settings.biometryEnabled)
    }

    func testSuccessfulStoreCompletesAndClearsThePendingPin() throws {
        let fixture = PinSetupFixture()
        let saved = expectation(description: "PIN saved")
        fixture.output.onSave = { saved.fulfill() }
        onMain { fixture.interactor.process(pin: "123456") }
        delivered(try fixture.secrets.finishSave(true)); delivered(saved)
        XCTAssertEqual(fixture.output.saved, 1)
        XCTAssertTrue(fixture.interactor.state == .submitedPincode)
        XCTAssertNil(fixture.interactor.pincode)
    }

    func testFailedStoreCannotReportThePinAsSaved() throws {
        let fixture = PinSetupFixture()
        let saved = forbidden("A failed secret write must not finish setup")
        fixture.output.onSave = { saved.fulfill() }
        onMain { fixture.interactor.process(pin: "123456") }
        delivered(try fixture.secrets.finishSave(false)); absent(saved)
        XCTAssertEqual(fixture.output.saved, 0)
        XCTAssertFalse(fixture.interactor.state == .submitedPincode)
    }

    func testTouchIdWaitsForTheUsersDecisionBeforeWriting() throws {
        let fixture = PinSetupFixture(.touchId)
        onMain { fixture.interactor.process(pin: "123456") }
        XCTAssertEqual(fixture.output.decisions.count, 1)
        XCTAssertTrue(try XCTUnwrap(fixture.output.decisions.first).0 == .touchId)
        XCTAssertTrue(fixture.secrets.saves.isEmpty)
        XCTAssertTrue(fixture.biometry.requests.isEmpty)
        XCTAssertTrue(fixture.interactor.state == .waitingBiometrics)
    }

    func testTouchIdOptInEnablesBiometryAndStoresTheOriginalPin() throws {
        let fixture = PinSetupFixture(.touchId)
        onMain { fixture.interactor.process(pin: "123456") }
        let decision = try XCTUnwrap(fixture.output.decisions.first).1
        onMain { decision(true) }
        XCTAssertNil(fixture.settings.biometryEnabled)
        delivered(try fixture.secrets.finishSave(true))
        XCTAssertEqual(fixture.settings.biometryEnabled, true)
        XCTAssertEqual(fixture.secrets.saves.map(\.value), ["123456"])
        XCTAssertEqual(fixture.output.saved, 1)
    }

    func testTouchIdOptOutStillSavesThePinWithoutEnablingBiometry() throws {
        let fixture = PinSetupFixture(.touchId)
        onMain { fixture.interactor.process(pin: "123456") }
        let decision = try XCTUnwrap(fixture.output.decisions.first).1
        onMain { decision(false) }
        XCTAssertNil(fixture.settings.biometryEnabled)
        delivered(try fixture.secrets.finishSave(true))
        XCTAssertEqual(fixture.settings.biometryEnabled, false)
        XCTAssertEqual(fixture.secrets.saves.map(\.value), ["123456"])
        XCTAssertTrue(fixture.biometry.requests.isEmpty)
    }

    func testFaceIdUsesALocalizedReasonAndWaitsForItsResponse() throws {
        let fixture = PinSetupFixture(.faceId)
        onMain { fixture.interactor.process(pin: "123456") }
        let request = try XCTUnwrap(fixture.biometry.requests.first)
        XCTAssertEqual(request.reason, R.string.localizable.askBiometryReason(preferredLanguages: ["en"]))
        XCTAssertEqual(request.queue.label, DispatchQueue.main.label)
        XCTAssertTrue(fixture.output.decisions.isEmpty)
        XCTAssertTrue(fixture.secrets.saves.isEmpty)
        delivered(try fixture.biometry.finish(true))
        XCTAssertNil(fixture.settings.biometryEnabled)
        delivered(try fixture.secrets.finishSave(true))
        XCTAssertEqual(fixture.settings.biometryEnabled, true)
        XCTAssertEqual(fixture.secrets.saves.map(\.value), ["123456"])
    }

    func testRejectedFaceIdStillAllowsPinSetupWithoutBiometry() throws {
        let fixture = PinSetupFixture(.faceId)
        onMain { fixture.interactor.process(pin: "123456") }
        delivered(try fixture.biometry.finish(false))
        XCTAssertNil(fixture.settings.biometryEnabled)
        delivered(try fixture.secrets.finishSave(true))
        XCTAssertEqual(fixture.settings.biometryEnabled, false)
        XCTAssertEqual(fixture.secrets.saves.map(\.value), ["123456"])
        XCTAssertEqual(fixture.output.saved, 1)
    }

    func testInputDuringTheBiometryDecisionCannotReplaceThePendingPin() throws {
        let fixture = PinSetupFixture(.touchId)
        onMain { fixture.interactor.process(pin: "123456"); fixture.interactor.process(pin: "654321") }
        XCTAssertEqual(fixture.output.decisions.count, 1)
        let decision = try XCTUnwrap(fixture.output.decisions.first).1
        onMain { decision(false) }
        XCTAssertEqual(fixture.secrets.saves.map(\.value), ["123456"])
    }

    func testInputDuringTheSecretWriteCannotStartAnotherWrite() {
        let fixture = PinSetupFixture()
        onMain { fixture.interactor.process(pin: "123456"); fixture.interactor.process(pin: "654321") }
        XCTAssertEqual(fixture.secrets.saves.map(\.value), ["123456"])
        XCTAssertEqual(fixture.interactor.pincode, "123456")
    }

    func testRepeatedBiometryDecisionDoesNotWriteOrChangePreferenceAgain() throws {
        let fixture = PinSetupFixture(.touchId)
        onMain { fixture.interactor.process(pin: "123456") }
        let decision = try XCTUnwrap(fixture.output.decisions.first).1
        onMain { decision(true); decision(false) }
        XCTAssertNil(fixture.settings.biometryEnabled)
        delivered(try fixture.secrets.finishSave(true))
        XCTAssertEqual(fixture.settings.biometryEnabled, true)
        XCTAssertEqual(fixture.secrets.saves.count, 1)
    }

    func testImmediateTouchDecisionReportsBothSetupTransitionsInOrder() {
        let fixture = PinSetupFixture(.touchId)
        onMain {
            fixture.interactor.process(pin: "123456")
            fixture.output.decisions.first?.1(false)
        }
        drainMain()
        XCTAssertEqual(fixture.output.setupStateNames, ["waitingBiometrics", "submitingPincode"])
        XCTAssertEqual(fixture.secrets.saves.count, 1)
    }
}

final class PinSetupRecoveryContractTests: PinAuthTestCase {
    func testFailedWriteClearsPendingPinAndAllowsAFreshSuccessfulSubmission() throws {
        let fixture = PinSetupFixture()
        onMain { fixture.interactor.process(pin: "123456") }
        delivered(try fixture.secrets.finishSave(false))
        drainMain()
        XCTAssertTrue(fixture.interactor.state == .saveFailed)
        XCTAssertNil(fixture.interactor.pincode)
        XCTAssertEqual(fixture.output.saved, 0)
        XCTAssertEqual(fixture.output.setupStateNames, ["submitingPincode", "saveFailed"])

        let saved = expectation(description: "Retried PIN persisted")
        fixture.output.onSave = { saved.fulfill() }
        onMain { fixture.interactor.process(pin: "654321") }
        XCTAssertEqual(fixture.secrets.saves.map(\.value), ["123456", "654321"])
        XCTAssertEqual(fixture.output.saved, 0)
        delivered(try fixture.secrets.finishSave(true, at: 1))
        delivered(saved)
        XCTAssertEqual(fixture.output.saved, 1)
        XCTAssertTrue(fixture.interactor.state == .submitedPincode)
        XCTAssertNil(fixture.interactor.pincode)
    }
}
