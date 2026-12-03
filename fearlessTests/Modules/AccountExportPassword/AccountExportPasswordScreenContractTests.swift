import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

final class AccountExportPasswordScreenContractTests: XCTestCase {
    func testNativeNibRegistersThePresenterOnce() throws {
        let f = try AccountExportPasswordScreenFixture()
        f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.setups, 1)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testWalletExportDisplaysItsWalletSpecificTitle() throws {
        let f = try AccountExportPasswordScreenFixture()
        XCTAssertEqual(f.screen.title, R.string.localizable.exportWallet(preferredLanguages: ["en"]))
    }

    func testSingleAccountExportDisplaysTheAccountExportTitle() throws {
        let f = try AccountExportPasswordScreenFixture(single: true)
        XCTAssertEqual(f.screen.title, R.string.localizable.commonExport(preferredLanguages: ["en"]))
    }

    func testBothPasswordFieldsStartSecureWithDoneKeys() throws {
        let f = try AccountExportPasswordScreenFixture()
        for field in try [f.password(), f.confirmation()] {
            XCTAssertTrue(field.textField.isSecureTextEntry)
            XCTAssertEqual(field.textField.returnKeyType, .done)
            XCTAssertTrue(field.delegate === f.screen)
        }
    }

    func testContinueIsDisabledBeforeModelsAreAvailable() throws {
        let f = try AccountExportPasswordScreenFixture(bind: false)
        XCTAssertFalse(f.screen.inputCompleted)
        XCTAssertFalse(try f.next().isEnabled)
    }

    func testPasswordAloneCannotEnableContinue() throws {
        let f = try AccountExportPasswordScreenFixture()
        try f.replace(f.password(), with: "synthetic-pass")
        XCTAssertFalse(f.screen.inputCompleted)
        XCTAssertFalse(try f.next().isEnabled)
    }

    func testConfirmationAloneCannotEnableContinue() throws {
        let f = try AccountExportPasswordScreenFixture()
        try f.replace(f.confirmation(), with: "synthetic-pass")
        XCTAssertFalse(f.screen.inputCompleted)
        XCTAssertFalse(try f.next().isEnabled)
    }

    func testCompletingBothFieldsEnablesContinueWithoutSubmitting() throws {
        let f = try AccountExportPasswordScreenFixture()
        try f.replace(f.password(), with: "synthetic-pass")
        try f.replace(f.confirmation(), with: "synthetic-pass")
        XCTAssertTrue(f.screen.inputCompleted)
        XCTAssertTrue(try f.next().isEnabled)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testClearingPasswordDisablesPreviouslyEnabledContinue() throws {
        let f = try completed()
        try f.replace(f.password(), with: "")
        XCTAssertFalse(f.screen.inputCompleted)
        XCTAssertFalse(try f.next().isEnabled)
        XCTAssertEqual(f.confirmationHandler.value, "synthetic-pass")
    }

    func testClearingConfirmationDisablesPreviouslyEnabledContinue() throws {
        let f = try completed()
        try f.replace(f.confirmation(), with: "")
        XCTAssertFalse(f.screen.inputCompleted)
        XCTAssertFalse(try f.next().isEnabled)
        XCTAssertEqual(f.passwordHandler.value, "synthetic-pass")
    }

    func testEachNativeFieldUpdatesOnlyItsOwnInputModel() throws {
        let f = try AccountExportPasswordScreenFixture()
        try f.replace(f.password(), with: "first-synthetic")
        try f.replace(f.confirmation(), with: "second-synthetic")
        XCTAssertEqual(f.passwordHandler.value, "first-synthetic")
        XCTAssertEqual(f.confirmationHandler.value, "second-synthetic")
    }

    func testFilteredPasswordReplacementDisplaysTheAcceptedValue() throws {
        let f = try AccountExportPasswordScreenFixture(digitsOnly: true)
        XCTAssertTrue(try f.replace(f.password(), with: "1234"))
        XCTAssertFalse(try f.replace(f.password(), with: "12x34"))
        XCTAssertEqual(f.passwordHandler.value, "1234")
        XCTAssertEqual(try f.password().text, "1234")
        XCTAssertEqual(f.confirmationHandler.value, "")
    }

    func testFilteredConfirmationReplacementDisplaysTheAcceptedValue() throws {
        let f = try AccountExportPasswordScreenFixture(digitsOnly: true)
        XCTAssertTrue(try f.replace(f.confirmation(), with: "567"))
        XCTAssertFalse(try f.replace(f.confirmation(), with: "5x67"))
        XCTAssertEqual(f.confirmationHandler.value, "567")
        XCTAssertEqual(try f.confirmation().text, "567")
        XCTAssertEqual(f.passwordHandler.value, "")
    }

    func testUnexpectedPasswordEditingEventResynchronizesWithItsModel() throws {
        let f = try completed()
        let field = try f.password()
        field.text = "unexpected-keyboard-text"
        field.sendActions(for: .editingChanged)
        XCTAssertEqual(field.text, "synthetic-pass")
        XCTAssertEqual(f.passwordHandler.value, "synthetic-pass")
    }

    func testUnexpectedConfirmationEditingEventResynchronizesWithItsModel() throws {
        let f = try completed()
        let field = try f.confirmation()
        field.text = "unexpected-keyboard-text"
        field.sendActions(for: .editingChanged)
        XCTAssertEqual(field.text, "synthetic-pass")
        XCTAssertEqual(f.confirmationHandler.value, "synthetic-pass")
    }

    func testRepeatedMismatchShowsOnlyOneLocalizedError() throws {
        let f = try AccountExportPasswordScreenFixture()
        f.screen.set(error: .passwordMismatch)
        f.screen.set(error: .passwordMismatch)
        XCTAssertEqual(f.errors().count, 1)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testEditingPasswordClearsThePreviousMismatch() throws {
        let f = try AccountExportPasswordScreenFixture()
        f.screen.set(error: .passwordMismatch)
        try f.replace(f.password(), with: "changed-synthetic")
        XCTAssertTrue(f.errors().isEmpty)
    }

    func testEditingConfirmationClearsThePreviousMismatch() throws {
        let f = try AccountExportPasswordScreenFixture()
        f.screen.set(error: .passwordMismatch)
        try f.replace(f.confirmation(), with: "changed-synthetic")
        XCTAssertTrue(f.errors().isEmpty)
    }

    func testClearingPasswordErrorRestoresTheOriginalBottomSpacing() throws {
        let f = try AccountExportPasswordScreenFixture()
        let original = try f.spacingBelowConfirmation()
        f.screen.set(error: .passwordMismatch)
        XCTAssertGreaterThan(try f.spacingBelowConfirmation(), original)
        try f.replace(f.password(), with: "changed-synthetic")
        XCTAssertEqual(try f.spacingBelowConfirmation(), original, accuracy: 0.5)
    }

    func testClearingConfirmationErrorRestoresTheOriginalBottomSpacing() throws {
        let f = try AccountExportPasswordScreenFixture()
        let original = try f.spacingBelowConfirmation()
        f.screen.set(error: .passwordMismatch)
        XCTAssertGreaterThan(try f.spacingBelowConfirmation(), original)
        try f.replace(f.confirmation(), with: "changed-synthetic")
        XCTAssertEqual(try f.spacingBelowConfirmation(), original, accuracy: 0.5)
    }

    func testPasswordEyeTogglesOnlyPasswordVisibilityAndPreservesText() throws {
        let f = try completed()
        let eye = try f.control("actionPasswordInputEyeToggle")
        eye.sendActions(for: .touchUpInside)
        XCTAssertFalse(try f.password().textField.isSecureTextEntry)
        XCTAssertTrue(try f.confirmation().textField.isSecureTextEntry)
        XCTAssertEqual(try f.password().text, "synthetic-pass")
        eye.sendActions(for: .touchUpInside)
        XCTAssertTrue(try f.password().textField.isSecureTextEntry)
        XCTAssertEqual(f.passwordHandler.value, "synthetic-pass")
    }

    func testConfirmationEyeTogglesOnlyConfirmationVisibilityAndPreservesText() throws {
        let f = try completed()
        let eye = try f.control("actionPasswordConfirmEyeToggle")
        eye.sendActions(for: .touchUpInside)
        XCTAssertFalse(try f.confirmation().textField.isSecureTextEntry)
        XCTAssertTrue(try f.password().textField.isSecureTextEntry)
        XCTAssertEqual(try f.confirmation().text, "synthetic-pass")
        eye.sendActions(for: .touchUpInside)
        XCTAssertTrue(try f.confirmation().textField.isSecureTextEntry)
    }

    func testContinueButtonForwardsOneExplicitProceedAction() throws {
        let f = try completed()
        try f.next().sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.proceeds, 1)
        XCTAssertEqual(f.output.setups, 1)
    }

    func testReturnOnIncompleteConfirmationDoesNotProceed() throws {
        let f = try AccountExportPasswordScreenFixture()
        XCTAssertFalse(try f.screen.animatedTextFieldShouldReturn(f.confirmation()))
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testReturnOnCompleteConfirmationProceedsExactlyOnce() throws {
        let f = try completed()
        XCTAssertFalse(try f.screen.animatedTextFieldShouldReturn(f.confirmation()))
        XCTAssertEqual(f.output.proceeds, 1)
    }

    func testReturnOnPasswordMovesFocusToEmptyConfirmation() throws {
        let f = try AccountExportPasswordScreenFixture()
        f.show()
        try f.replace(f.password(), with: "synthetic-pass")
        XCTAssertTrue(try f.password().becomeFirstResponder())
        XCTAssertFalse(try f.screen.animatedTextFieldShouldReturn(f.password()))
        XCTAssertTrue(try f.confirmation().textField.isFirstResponder)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testLocalizationBeforeLoadingDoesNotSetUpThePresenter() throws {
        let f = try AccountExportPasswordScreenFixture(load: false)
        f.screen.applyLocalization()
        XCTAssertFalse(f.screen.isViewLoaded)
        XCTAssertEqual(f.output.setups, 0)
    }

    func testLocalizationRebindPreservesInputAndVisibleMismatch() throws {
        let f = try completed()
        f.screen.set(error: .passwordMismatch)
        f.screen.applyLocalization()
        XCTAssertEqual(try f.password().text, "synthetic-pass")
        XCTAssertEqual(try f.confirmation().text, "synthetic-pass")
        XCTAssertEqual(f.errors().count, 1)
        XCTAssertEqual(f.output.setups, 1)
    }

    func testKeyboardOcclusionAddsOnlyTheCoveredScrollInset() throws {
        let f = try AccountExportPasswordScreenFixture()
        f.show()
        let scroll = try XCTUnwrap(f.descendants(UIScrollView.self).first)
        let before = UIEdgeInsets(top: 7, left: 3, bottom: 0, right: 5)
        scroll.contentInset = before
        let frame = CGRect(x: 0, y: f.screen.view.bounds.height - 300, width: 390, height: 300)
        f.screen.updateWhileKeyboardFrameChanging(frame)
        let local = f.screen.view.convert(frame, from: nil)
        XCTAssertEqual(scroll.contentInset.bottom, max(0, scroll.frame.maxY - local.minY), accuracy: 0.1)
        XCTAssertEqual(scroll.contentInset.top, before.top)
        XCTAssertEqual(scroll.contentInset.left, before.left)
        XCTAssertEqual(scroll.contentInset.right, before.right)
    }

    func testOffscreenKeyboardClearsTheScrollInset() throws {
        let f = try AccountExportPasswordScreenFixture()
        f.show()
        let scroll = try XCTUnwrap(f.descendants(UIScrollView.self).first)
        scroll.contentInset.bottom = 300
        f.screen.updateWhileKeyboardFrameChanging(CGRect(x: 0, y: f.screen.view.bounds.height + 10, width: 390, height: 300))
        XCTAssertEqual(scroll.contentInset.bottom, 0)
    }

    func testKeyboardHandlerIsReusedWhileVisibleAndReleasedOnDisappearance() throws {
        let f = try AccountExportPasswordScreenFixture()
        f.screen.viewWillAppear(false)
        let handler = try XCTUnwrap(f.screen.keyboardHandler)
        f.screen.viewWillAppear(false)
        XCTAssertTrue(f.screen.keyboardHandler === handler)
        f.screen.viewDidDisappear(false)
        XCTAssertNil(f.screen.keyboardHandler)
    }

    private func completed() throws -> AccountExportPasswordScreenFixture {
        let f = try AccountExportPasswordScreenFixture()
        try f.replace(f.password(), with: "synthetic-pass")
        try f.replace(f.confirmation(), with: "synthetic-pass")
        return f
    }
}
