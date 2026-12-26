import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ImportUIEditingContractTests: XCTestCase {
    func testAcceptedTextReplacementValidatesNormalizedInputWithoutDuplicateDidChangeValidation() throws {
        let fixture = try ImportUIFixture()
        let handler = InputHandler(normalizer: MnemonicTextNormalizer())
        fixture.view.setSource(type: .mnemonic, chainType: .both, selectable: true)
        fixture.view.setSource(viewModel: InputViewModel(inputHandler: handler))
        let textView = fixture.root.textView
        let replacement = "one  two\nthree"
        XCTAssertTrue(fixture.view.textView(
            textView,
            shouldChangeTextIn: NSRange(location: 0, length: 0),
            replacementText: replacement
        ))
        textView.text = replacement // UIKit applies an accepted replacement before didChange.
        fixture.view.textViewDidChange(textView)
        XCTAssertEqual(handler.value, replacement)
        XCTAssertEqual(fixture.output.inputs, ["one two three"])
        XCTAssertTrue(fixture.root.textPlaceholderLabel.isHidden)
    }

    func testReturnKeyDoesNotInsertOrValidateANewline() throws {
        let fixture = try ImportUIFixture()
        let model = fixture.model("existing")
        fixture.view.setSource(viewModel: model)
        XCTAssertFalse(fixture.view.textView(
            fixture.root.textView,
            shouldChangeTextIn: NSRange(location: 8, length: 0),
            replacementText: "\n"
        ))
        XCTAssertEqual(model.inputHandler.value, "existing")
        XCTAssertTrue(fixture.output.inputs.isEmpty)
    }

    func testUnboundSourceRejectsChangesWithoutCallingPresenterValidation() throws {
        let fixture = try ImportUIFixture()
        XCTAssertFalse(fixture.view.textView(
            fixture.root.textView,
            shouldChangeTextIn: NSRange(location: 0, length: 0),
            replacementText: "text"
        ))
        XCTAssertTrue(fixture.output.inputs.isEmpty)
    }

    func testProcessedTextReplacementUpdatesDisplayAndValidatesTheProcessedValue() throws {
        let fixture = try ImportUIFixture()
        let handler = InputHandler(processor: NumbersAndSlashesProcessor())
        fixture.view.setSource(type: .seed, chainType: .substrate, selectable: true)
        fixture.view.setSource(viewModel: InputViewModel(inputHandler: handler))
        XCTAssertFalse(fixture.view.textView(
            fixture.root.textView,
            shouldChangeTextIn: NSRange(location: 0, length: 0),
            replacementText: "a1/2b"
        ))
        XCTAssertEqual(handler.value, "1/2")
        XCTAssertEqual(fixture.root.textView.text, "1/2")
        XCTAssertEqual(fixture.output.inputs, ["1/2"])
    }

    func testDeletingSourceRestoresPlaceholderAndDisablesContinue() throws {
        let fixture = try ImportUIFixture()
        fixture.bindTextSource("words", name: "Wallet")
        let textView = fixture.root.textView
        XCTAssertTrue(fixture.view.textView(
            textView,
            shouldChangeTextIn: NSRange(location: 0, length: 5),
            replacementText: ""
        ))
        textView.text = ""
        fixture.view.textViewDidChange(textView)
        XCTAssertFalse(fixture.root.textPlaceholderLabel.isHidden)
        XCTAssertFalse(fixture.root.nextButton.isEnabled)
        XCTAssertEqual(fixture.output.inputs, [""])
    }

    func testUsernameEditingEventReconcilesDisplayWithTheInputHandler() throws {
        let fixture = try ImportUIFixture()
        fixture.bindTextSource("words")
        let field = fixture.root.usernameTextField.animatedInputField
        XCTAssertTrue(fixture.view.animatedTextField(
            field,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "Wallet"
        ))
        field.text = "keyboard divergence"
        field.sendActions(for: .editingChanged)
        XCTAssertEqual(field.text, "Wallet")
        XCTAssertTrue(fixture.root.nextButton.isEnabled)
    }

    func testPasswordEditingEventEnablesKeystoreOnlyAfterAllVisibleInputsArePresent() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setSource(type: .keystore, chainType: .substrate, selectable: true)
        fixture.view.setSource(viewModel: fixture.model("synthetic.json"))
        fixture.view.setName(viewModel: fixture.model("Wallet"), visible: true)
        let model = fixture.model()
        fixture.view.setPassword(viewModel: model)
        XCTAssertTrue(fixture.root.passwordTextField.isUserInteractionEnabled)
        XCTAssertFalse(fixture.root.nextButton.isEnabled)
        let field = fixture.root.passwordTextField.animatedInputField
        XCTAssertTrue(fixture.view.animatedTextField(
            field,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "fixture"
        ))
        field.text = "stale"
        field.sendActions(for: .editingChanged)
        XCTAssertEqual(field.text, "fixture")
        XCTAssertEqual(model.inputHandler.value, "fixture")
        XCTAssertTrue(fixture.root.nextButton.isEnabled)
        fixture.view.setPassword(viewModel: model)
        XCTAssertFalse(fixture.root.passwordTextField.isUserInteractionEnabled)
    }

    func testRejectedProcessedNameUpdatesDisplayAndContinueWithoutAnEditingEvent() throws {
        let fixture = try ImportUIFixture()
        fixture.bindTextSource("words")
        let handler = InputHandler(processor: NumbersAndSlashesProcessor())
        fixture.view.setName(viewModel: InputViewModel(inputHandler: handler), visible: true)
        let field = fixture.root.usernameTextField.animatedInputField
        XCTAssertFalse(fixture.view.animatedTextField(
            field,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "name12"
        ))
        XCTAssertEqual(field.text, "12")
        XCTAssertEqual(handler.value, "12")
        XCTAssertTrue(fixture.root.nextButton.isEnabled)
    }

    func testDerivationDelegatesRouteIndependentModelsAndReconcileEditingEvents() throws {
        let fixture = try ImportUIFixture()
        let substrate = fixture.model(required: false)
        let ethereum = InputViewModel(inputHandler: InputHandler(
            required: false,
            processor: NumbersAndSlashesProcessor()
        ))
        fixture.view.bind(substrateViewModel: substrate)
        fixture.view.bind(ethereumViewModel: ethereum)
        let subField = fixture.root.substrateDerivationPathField
        let ethField = fixture.root.ethereumDerivationPathField
        XCTAssertTrue(fixture.view.textField(
            subField,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "//Alice"
        ))
        subField.text = "stale"
        subField.sendActions(for: .editingChanged)
        XCTAssertEqual(subField.text, "//Alice")
        XCTAssertFalse(fixture.view.textField(
            ethField,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "m/44'/60'"
        ))
        XCTAssertEqual(ethField.text, "/44/60")
        ethField.text = "stale"
        ethField.sendActions(for: .editingChanged)
        XCTAssertEqual(ethField.text, "/44/60")
        XCTAssertEqual(substrate.inputHandler.value, "//Alice")
        XCTAssertEqual(ethereum.inputHandler.value, "/44/60")
        XCTAssertEqual(fixture.output.actions, ["setup"])
    }

    func testEndEditingAndReturnValidateOnlyTheirOwnDerivationField() throws {
        let fixture = try ImportUIFixture()
        fixture.view.textFieldDidEndEditing(fixture.root.substrateDerivationPathField)
        fixture.view.textFieldDidEndEditing(fixture.root.ethereumDerivationPathField)
        XCTAssertFalse(fixture.view.textFieldShouldReturn(fixture.root.substrateDerivationPathField))
        XCTAssertFalse(fixture.view.textFieldShouldReturn(fixture.root.ethereumDerivationPathField))
        XCTAssertEqual(fixture.output.actions, ["setup", "substrate", "ethereum", "substrate", "ethereum"])
        XCTAssertFalse(
            fixture.view
                .animatedTextFieldShouldReturn(fixture.root.usernameTextField.animatedInputField)
        )
        XCTAssertFalse(
            fixture.view
                .animatedTextFieldShouldReturn(fixture.root.passwordTextField.animatedInputField)
        )
        XCTAssertEqual(fixture.output.actions.count, 5)
    }

    func testUnrelatedTextFieldsPassThroughWithoutModifyingBoundInputs() throws {
        let fixture = try ImportUIFixture()
        fixture.bindTextSource("words", name: "Wallet")
        let plain = UITextField()
        let animated = AnimatedTextField()
        XCTAssertTrue(fixture.view.textField(
            plain,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "x"
        ))
        XCTAssertTrue(fixture.view.animatedTextField(
            animated,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "x"
        ))
        fixture.view.textFieldDidEndEditing(plain)
        XCTAssertFalse(fixture.view.textFieldShouldReturn(plain))
        XCTAssertEqual(fixture.root.usernameTextField.text, "Wallet")
        XCTAssertEqual(fixture.output.actions, ["setup"])
    }
}
