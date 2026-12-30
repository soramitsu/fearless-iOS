import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

final class PinSetupScreenContractTests: XCTestCase {
    func testLoadingTheNativeNibRegistersTheScreenExactlyOnce() throws {
        let f = try PinSetupScreenFixture(); f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.loads, 1)
        XCTAssertTrue(f.output.loadedView === f.screen)
        XCTAssertTrue(try f.pin().delegate === f.screen)
    }

    func testCreateModeUsesSixSecureFieldsAndCreationTitle() throws {
        let f = try PinSetupScreenFixture()
        XCTAssertEqual(try f.pin().mode, .create)
        XCTAssertEqual(try f.pin().securedCharacterFieldsView?.numberOfCharacters, 6)
        XCTAssertTrue(f.texts.contains(R.string.localizable.createNewPincode(preferredLanguages: ["en"])))
    }

    func testSecuredEntryUsesMaskedFieldsAndEntryTitle() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput)
        XCTAssertEqual(try f.pin().mode, .securedInput)
        XCTAssertTrue(try f.pin().activeFieldsView is SecuredCharacterFieldsView)
        XCTAssertTrue(f.texts.contains(R.string.localizable.pincodeEnterPinCode(preferredLanguages: ["en"])))
    }

    func testUnsecuredEntryUsesVisibleCharacterFields() throws {
        let f = try PinSetupScreenFixture(mode: .unsecuredInput)
        XCTAssertTrue(try f.pin().activeFieldsView is CharacterFieldsView)
        try f.enter("123456")
        XCTAssertEqual(f.output.pins, ["123456"])
    }

    func testFirstCodeRequiresConfirmationBeforeSubmission() throws {
        let f = try PinSetupScreenFixture(); try f.enter("123456")
        XCTAssertEqual(try f.pin().creationState, .confirm)
        XCTAssertTrue(f.output.pins.isEmpty)
        XCTAssertTrue(f.texts.contains(R.string.localizable.pincodeConfirmPinCode(preferredLanguages: ["en"])))
    }

    func testMatchingConfirmationSubmitsTheExactSyntheticCode() throws {
        let f = try PinSetupScreenFixture(); try f.enter("123456"); try f.enter("123456")
        XCTAssertEqual(f.output.pins, ["123456"])
    }

    func testMismatchedConfirmationDoesNotSubmitAndAllowsRetry() throws {
        let f = try PinSetupScreenFixture(); try f.enter("123456"); try f.enter("654321")
        XCTAssertTrue(f.output.pins.isEmpty)
        XCTAssertEqual(try f.pin().creationState, .confirm)
        XCTAssertTrue(try f.pin().activeFieldsView.isEmpty)
        try f.enter("123456")
        XCTAssertEqual(f.output.pins, ["123456"])
    }

    func testPartialSecuredEntryDoesNotSubmitPrematurely() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput); try f.enter("12345")
        XCTAssertTrue(f.output.pins.isEmpty)
        try f.enter("6"); XCTAssertEqual(f.output.pins, ["123456"])
    }

    func testBackspaceRemovesOnlyTheLastEnteredDigit() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput); try f.enter("123")
        try f.control("pin-backspace").sendActions(for: .touchUpInside)
        try f.enter("4567")
        XCTAssertEqual(f.output.pins, ["124567"])
    }

    func testWrongSecuredCodeClearsInputBeforeAnotherAttempt() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput); try f.enter("123456")
        f.screen.didReceiveWrongPincode()
        XCTAssertTrue(try f.pin().activeFieldsView.isEmpty)
        try f.enter("654321"); XCTAssertEqual(f.output.pins, ["123456", "654321"])
    }

    func testWrongCodeNotificationCannotEraseAnUnfinishedCreation() throws {
        let f = try PinSetupScreenFixture(); try f.enter("123")
        f.screen.didReceiveWrongPincode()
        XCTAssertEqual(try String(f.pin().activeFieldsView.allCharacters()), "123")
    }

    func testConfirmationHidesTheOuterNavigationWithoutAnimatingIt() throws {
        let f = try PinSetupScreenFixture(); try f.enter("123456")
        XCTAssertTrue(f.navigation.isNavigationBarHidden)
        XCTAssertEqual(f.navigation.changes.count, 1)
        XCTAssertFalse(try XCTUnwrap(f.navigation.changes.first).1)
    }

    func testBackFromConfirmationRestoresCreationAndOuterNavigation() throws {
        let f = try PinSetupScreenFixture(); try f.enter("123456")
        XCTAssertTrue(try f.screen.navigationBar(f.bar(), shouldPop: UINavigationItem()))
        XCTAssertEqual(try f.pin().creationState, .normal)
        XCTAssertTrue(try f.pin().activeFieldsView.isEmpty)
        XCTAssertFalse(f.navigation.isNavigationBarHidden)
        XCTAssertTrue(f.texts.contains(R.string.localizable.createNewPincode(preferredLanguages: ["en"])))
        XCTAssertTrue(f.output.pins.isEmpty)
    }

    func testBackFromConfirmationDiscardsThePreviousCode() throws {
        let f = try PinSetupScreenFixture(); try f.enter("123456")
        _ = try f.screen.navigationBar(f.bar(), shouldPop: UINavigationItem())
        try f.enter("654321"); try f.enter("654321")
        XCTAssertEqual(f.output.pins, ["654321"])
    }

    func testStandaloneConfirmationAddsItsOwnBackItem() throws {
        let f = try PinSetupScreenFixture(navigation: false)
        let initial = try f.bar().items?.count ?? 0
        try f.enter("123456")
        XCTAssertEqual(try f.bar().items?.count, initial + 1)
    }

    func testOnlyCancellableScreensExposeTheNativeCancelButton() throws {
        let fixed = try PinSetupScreenFixture(); XCTAssertNil(fixed.cancel())
        let cancellable = try PinSetupScreenFixture(cancellable: true)
        XCTAssertEqual(try XCTUnwrap(cancellable.cancel()).title(for: .normal), R.string.localizable.commonCancel(preferredLanguages: ["en"]))
    }

    func testNativeCancelButtonForwardsCancellationWithoutSubmitting() throws {
        let f = try PinSetupScreenFixture(cancellable: true); try f.enter("123")
        try XCTUnwrap(f.cancel()).sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.cancellations, 1)
        XCTAssertTrue(f.output.pins.isEmpty)
    }

    func testBiometryUnavailableCompletesWithoutShowingAnAlert() throws {
        let f = try PinSetupScreenFixture(); var decisions: [Bool] = []
        f.screen.didRequestBiometryUsage(biometryType: .none) { decisions.append($0) }
        XCTAssertEqual(decisions, [true]); XCTAssertNil(f.screen.presentedViewController)
    }

    func testTouchIdConsentPresentsUseAndSkipWithoutDecidingForTheUser() throws {
        let f = try PinSetupScreenFixture(); f.show(); var decisions: [Bool] = []
        f.screen.didRequestBiometryUsage(biometryType: .touchId) { decisions.append($0) }
        let alert = try XCTUnwrap(f.screen.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.title, R.string.localizable.askTouchidTitle(preferredLanguages: ["en"]))
        XCTAssertEqual(alert.actions.map(\.style), [.default, .cancel])
        XCTAssertTrue(decisions.isEmpty)
    }

    func testFaceIdConsentPresentsTheCorrectExplanationAndChoices() throws {
        let f = try PinSetupScreenFixture(); f.show()
        f.screen.didRequestBiometryUsage(biometryType: .faceId) { _ in XCTFail("Consent requires user input") }
        let alert = try XCTUnwrap(f.screen.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.message, R.string.localizable.askFaceidMessage(preferredLanguages: ["en"]))
        XCTAssertEqual(alert.actions.map(\.title), [R.string.localizable.commonUse(preferredLanguages: ["en"]), R.string.localizable.commonSkip(preferredLanguages: ["en"])])
    }

    func testAvailableBiometryEnablesTheNativeAccessoryAndIcon() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput)
        f.screen.didChangeAccessoryState(enabled: true, availableBiometryType: .faceId)
        XCTAssertTrue(try XCTUnwrap(f.pin().numpadView).supportsAccessoryControl)
        XCTAssertNotNil(try f.pin().numpadView?.accessoryIcon)
    }

    func testUnavailableBiometryRemovesTheAccessoryAfterItWasEnabled() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput)
        f.screen.didChangeAccessoryState(enabled: true, availableBiometryType: .touchId)
        f.screen.didChangeAccessoryState(enabled: false, availableBiometryType: .none)
        XCTAssertFalse(try XCTUnwrap(f.pin().numpadView).supportsAccessoryControl)
        XCTAssertNil(try f.pin().numpadView?.accessoryIcon)
    }

    func testAccessorySelectionRequestsBiometricAuthenticationOnly() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput)
        let pin = try f.pin(); let numpad = try XCTUnwrap(pin.numpadView)
        pin.numpadViewDidSelectAccessoryControl(numpad)
        XCTAssertEqual(f.output.biometricRequests, 1)
        XCTAssertTrue(f.output.pins.isEmpty)
    }

    func testAccessibilityIdentifiersReachEveryDigitAndSecureInput() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput)
        XCTAssertEqual(f.screen.view.accessibilityIdentifier, "pin-main")
        for digit in 0 ... 9 {
            XCTAssertNotNil(try f.control("pin-key-\(digit)"))
        }
        XCTAssertNotNil(try f.control("pin-backspace"))
        XCTAssertEqual(try (f.pin().activeFieldsView as? UIView)?.accessibilityIdentifier, "pin-input")
    }

    func testLocalizationBeforeLoadingDoesNotStartThePresenter() throws {
        let f = try PinSetupScreenFixture(load: false)
        f.screen.applyLocalization()
        XCTAssertFalse(f.screen.isViewLoaded); XCTAssertEqual(f.output.loads, 0)
    }

    func testLocalizationRebindPreservesPartialSecureInput() throws {
        let f = try PinSetupScreenFixture(mode: .securedInput); try f.enter("123")
        f.screen.localizableTopTitle = LocalizableResource { "Changed \($0.identifier)" }
        f.screen.applyLocalization()
        XCTAssertEqual(f.screen.topLabel.text, "Changed en")
        XCTAssertEqual(try String(f.pin().activeFieldsView.allCharacters()), "123")
        XCTAssertEqual(f.output.loads, 1)
    }

    func testLocalizationRebindPreservesConfirmationAndItsTitle() throws {
        let f = try PinSetupScreenFixture(); try f.enter("123456"); f.screen.applyLocalization()
        XCTAssertEqual(try f.pin().creationState, .confirm)
        XCTAssertTrue(f.texts.contains(R.string.localizable.pincodeConfirmPinCode(preferredLanguages: ["en"])))
        XCTAssertTrue(f.output.pins.isEmpty)
    }
}
