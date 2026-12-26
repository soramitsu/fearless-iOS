import SoraUI
import UIKit
import XCTest
@testable import fearless

final class PinSetupNativeInputContractTests: XCTestCase {
    func testUnsecuredEntryRequiresSixDigitsBeforeSubmitting() throws {
        let f = try PinSetupScreenFixture(mode: .unsecuredInput)
        try f.enter("1234")
        XCTAssertTrue(f.output.pins.isEmpty, "Four entered digits must not submit a six-digit PIN")
        try f.enter("56")
        XCTAssertEqual(f.output.pins, ["123456"])
    }

    func testEnabledNativeBiometryButtonForwardsOneAuthenticationRequest() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput)
        f.screen.didChangeAccessoryState(enabled: true, availableBiometryType: .faceId)
        try XCTUnwrap(f.pin().numpadView).setupAccessory(accessibilityId: "pin-native-biometry")
        let button = try f.control("pin-native-biometry")
        XCTAssertTrue(button.isEnabled)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.biometricRequests, 1)
        XCTAssertTrue(f.output.pins.isEmpty)
        XCTAssertEqual(f.output.cancellations, 0)
    }

    func testNativeBiometryButtonPreservesPartiallyEnteredPin() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput)
        try f.enter("123")
        f.screen.didChangeAccessoryState(enabled: true, availableBiometryType: .touchId)
        try XCTUnwrap(f.pin().numpadView).setupAccessory(accessibilityId: "pin-native-biometry")
        try f.control("pin-native-biometry").sendActions(for: .touchUpInside)
        XCTAssertEqual(try String(f.pin().activeFieldsView.allCharacters()), "123")
        XCTAssertEqual(f.output.biometricRequests, 1)
        XCTAssertTrue(f.output.pins.isEmpty)
    }
}
