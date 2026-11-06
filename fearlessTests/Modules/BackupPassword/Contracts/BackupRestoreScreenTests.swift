import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BackupRestoreScreenTests: XCTestCase {
    func screen() throws -> (BackupPasswordViewController, BackupRestoreScreenOutput) {
        let output = BackupRestoreScreenOutput()
        let view = try BackupPasswordViewController(output: output, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        view.loadViewIfNeeded()
        view.view.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        view.view.layoutIfNeeded()
        return (view, output)
    }

    func testScreenLoadsOnceAndRoutesNativeButtons() throws {
        let (view, output) = try screen()
        view.loadViewIfNeeded()
        view.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        view.rootView.continueButton.set(enabled: true)
        view.rootView.continueButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.loads, 1)
        XCTAssertEqual(output.backs, 1)
        XCTAssertEqual(output.continues, 1)
    }

    func testPasswordStartsSecureAndNativeEyeTogglePreservesText() throws {
        let (view, _) = try screen()
        let field = try XCTUnwrap(view.rootView.passwordTextField.animatedInputField.textField)
        field.text = "synthetic-password"
        XCTAssertTrue(field.isSecureTextEntry)
        view.rootView.passwordTextField.rightButton.sendActions(for: .touchUpInside)
        XCTAssertFalse(field.isSecureTextEntry)
        XCTAssertEqual(field.text, "synthetic-password")
        view.rootView.passwordTextField.rightButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(field.isSecureTextEntry)
        XCTAssertEqual(field.text, "synthetic-password")
    }

    func testTypingEnablesContinueAndClearingDisablesIt() throws {
        let (view, _) = try screen()
        let model = InputViewModel(inputHandler: InputHandler(predicate: NSPredicate.notEmpty))
        view.setPasswordInputViewModel(model)
        let field = view.rootView.passwordTextField.animatedInputField
        XCTAssertFalse(view.rootView.continueButton.isEnabled)
        XCTAssertTrue(view.animatedTextField(field, shouldChangeCharactersIn: NSRange(location: 0, length: 0), replacementString: "synthetic"))
        field.text = "synthetic"
        field.sendActions(for: .editingChanged)
        XCTAssertTrue(view.rootView.continueButton.isEnabled)
        XCTAssertEqual(model.inputHandler.value, "synthetic")
        XCTAssertTrue(view.animatedTextField(field, shouldChangeCharactersIn: NSRange(location: 0, length: 9), replacementString: ""))
        field.text = ""
        field.sendActions(for: .editingChanged)
        XCTAssertFalse(view.rootView.continueButton.isEnabled)
    }

    func testRebindingEmptyPasswordClearsOldTextAndDisablesContinue() throws {
        let (view, _) = try screen()
        let old = InputViewModel(inputHandler: InputHandler(predicate: NSPredicate.notEmpty))
        _ = old.inputHandler.didReceiveReplacement("synthetic", for: NSRange(location: 0, length: 0))
        view.setPasswordInputViewModel(old)
        view.rootView.passwordTextField.animatedInputField.sendActions(for: .editingChanged)
        XCTAssertEqual(view.rootView.passwordTextField.text, "synthetic")
        XCTAssertTrue(view.rootView.continueButton.isEnabled)
        let empty = InputViewModel(inputHandler: InputHandler(predicate: NSPredicate.notEmpty))
        view.setPasswordInputViewModel(empty)
        XCTAssertEqual(view.rootView.passwordTextField.text, "")
        XCTAssertFalse(view.rootView.continueButton.isEnabled)
    }

    func testRebindingFilledPasswordImmediatelyDisplaysCurrentValue() throws {
        let (view, _) = try screen()
        let model = InputViewModel(inputHandler: InputHandler(predicate: NSPredicate.notEmpty))
        _ = model.inputHandler.didReceiveReplacement("synthetic-current", for: NSRange(location: 0, length: 0))
        view.setPasswordInputViewModel(model)
        XCTAssertEqual(view.rootView.passwordTextField.text, "synthetic-current")
        XCTAssertTrue(view.rootView.continueButton.isEnabled)
    }

    func testWalletNameRebindingAndLocalizationReachVisibleControls() throws {
        let (view, _) = try screen()
        view.didReceive(walletName: "First synthetic wallet")
        view.didReceive(walletName: "Current synthetic wallet")
        view.applyLocalization()
        XCTAssertEqual(view.rootView.walletNameLabel.text, "Current synthetic wallet")
        XCTAssertEqual(view.rootView.continueButton.imageWithTitleView?.title, R.string.localizable.commonContinue(preferredLanguages: ["en"]))
        XCTAssertEqual(view.rootView.descriptionLabel.text, R.string.localizable.backupPasswordDescription(preferredLanguages: ["en"]))
    }

    func testReturnAndKeyboardGeometryDoNotTriggerRestore() throws {
        let (view, output) = try screen()
        XCTAssertFalse(view.animatedTextFieldShouldReturn(view.rootView.passwordTextField.animatedInputField))
        XCTAssertEqual(view.offsetFromKeyboardWithInset(120), UIConstants.bigOffset)
        XCTAssertNotNil(view.target)
        XCTAssertEqual(output.continues, 0)
    }

    func testNativeButtonClosuresDoNotRetainReleasedScreen() throws {
        var view: BackupPasswordViewController? = try screen().0
        let back = view?.rootView.navigationBar.backButton
        let eye = view?.rootView.passwordTextField.rightButton
        let next = view?.rootView.continueButton
        weak var released = view
        view = nil
        XCTAssertNil(released)
        back?.sendActions(for: .touchUpInside)
        eye?.sendActions(for: .touchUpInside)
        next?.sendActions(for: .touchUpInside)
    }
}
