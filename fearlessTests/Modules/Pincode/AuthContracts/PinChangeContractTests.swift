import Foundation
import XCTest
@testable import fearless

final class PinChangeContractTests: PinAuthTestCase {
    func testChangingPinWaitsForTheExactSecretWriteBeforeCompletion() throws {
        let secrets = PinSecretProbe(); let output = PinAuthOutput()
        let interactor = PinChangeInteractor(secretManager: secrets); interactor.presenter = output
        let saved = expectation(description: "Changed PIN saved"); output.onSave = { saved.fulfill() }
        onMain { interactor.process(pin: "654321") }
        XCTAssertEqual(secrets.saves.map(\.value), ["654321"])
        XCTAssertEqual(secrets.saves.map(\.tag), [KeystoreTag.pincode.rawValue])
        XCTAssertEqual(output.saved, 0)
        delivered(try secrets.finishSave(true)); delivered(saved)
        XCTAssertEqual(output.saved, 1)
        XCTAssertEqual(secrets.removeCount, 0)
    }

    func testFailedPinChangeCannotReportSuccess() throws {
        let secrets = PinSecretProbe(); let output = PinAuthOutput()
        let interactor = PinChangeInteractor(secretManager: secrets); interactor.presenter = output
        let saved = forbidden("Failed PIN change must not report success"); output.onSave = { saved.fulfill() }
        onMain { interactor.process(pin: "654321") }
        delivered(try secrets.finishSave(false)); absent(saved)
        XCTAssertEqual(output.saved, 0)
    }

    func testPendingPinChangeCallbackDoesNotRetainItsInteractor() throws {
        let secrets = PinSecretProbe(); let output = PinAuthOutput()
        var interactor: PinChangeInteractor? = PinChangeInteractor(secretManager: secrets)
        interactor?.presenter = output
        weak var released = interactor
        onMain { interactor?.process(pin: "654321") }
        interactor = nil; drainMain()
        XCTAssertNil(released)
        delivered(try secrets.finishSave(true))
        XCTAssertEqual(output.saved, 0)
    }
}
