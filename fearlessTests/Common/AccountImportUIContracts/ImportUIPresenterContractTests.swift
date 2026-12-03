import Cuckoo
import XCTest
@testable import fearless

@MainActor
final class ImportUIPresenterContractTests: XCTestCase {
    func testActualMnemonicPresenterHandlersAllowEmptyOptionalDerivations() throws {
        let fixture = try ImportUIPresenterFixture(source: .mnemonic)
        XCTAssertTrue(try XCTUnwrap(fixture.presenter.sourceViewModel).inputHandler.required)
        XCTAssertTrue(try XCTUnwrap(fixture.presenter.usernameViewModel).inputHandler.required)
        XCTAssertFalse(try XCTUnwrap(fixture.presenter.substrateDerivationPathViewModel).inputHandler.required)
        XCTAssertFalse(try XCTUnwrap(fixture.presenter.ethereumDerivationPathViewModel).inputHandler.required)
        XCTAssertFalse(fixture.view.rootView.nextButton.isEnabled)
        try fixture.enterSourceAndName()
        XCTAssertTrue(fixture.view.rootView.nextButton.isEnabled)
        XCTAssertEqual(fixture.view.rootView.substrateDerivationPathField.text, "")
        XCTAssertEqual(fixture.view.rootView.ethereumDerivationPathField.text, "")
        verify(fixture.interactor, times(1)).setup()
        verify(fixture.interactor, never()).importMetaAccount(request: any())
    }

    func testActualKeystorePresenterWaitsForTheRequiredPasswordAfterUploadBinding() throws {
        let fixture = try ImportUIPresenterFixture(source: .keystore)
        let source = try XCTUnwrap(fixture.presenter.sourceViewModel)
        let name = try XCTUnwrap(fixture.presenter.usernameViewModel)
        source.inputHandler.changeValue(to: "synthetic.json")
        name.inputHandler.changeValue(to: "Wallet")
        fixture.view.setSource(viewModel: source)
        fixture.view.setName(viewModel: name, visible: true)
        XCTAssertTrue(try XCTUnwrap(fixture.presenter.passwordViewModel).inputHandler.required)
        XCTAssertFalse(fixture.view.rootView.nextButton.isEnabled)
        let field = fixture.view.rootView.passwordTextField.animatedInputField
        XCTAssertTrue(fixture.view.animatedTextField(
            field,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "fixture password"
        ))
        field.text = "fixture password"
        field.sendActions(for: .editingChanged)
        XCTAssertTrue(fixture.view.rootView.nextButton.isEnabled)
        verify(fixture.interactor, never()).importMetaAccount(request: any())
    }

    func testSourcePickerLeavingKeystoreDoesNotKeepItsHiddenPasswordRequired() throws {
        let fixture = try ImportUIPresenterFixture(source: .keystore)
        XCTAssertTrue(try XCTUnwrap(fixture.presenter.passwordViewModel).inputHandler.value.isEmpty)
        try fixture.select(.mnemonic)
        XCTAssertNil(fixture.presenter.passwordViewModel)
        XCTAssertTrue(fixture.view.rootView.passwordContainerView.isHidden)
        XCTAssertTrue(fixture.view.rootView.uploadViewContainer.isHidden)
        try fixture.enterSourceAndName()
        XCTAssertTrue(
            fixture.view.rootView.nextButton.isEnabled,
            "A discarded JSON password must not block the visible mnemonic form"
        )
        verify(fixture.interactor, never()).importMetaAccount(request: any())
    }

    func testActualLegacyTonSelectionRemovesDerivationModelsAndKeepsTextEntryUsable() throws {
        let fixture = try ImportUIPresenterFixture(source: .mnemonic)
        try fixture.select(.legacyTonMnemonic)
        XCTAssertNil(fixture.presenter.substrateDerivationPathViewModel)
        XCTAssertNil(fixture.presenter.ethereumDerivationPathViewModel)
        XCTAssertNil(fixture.presenter.passwordViewModel)
        XCTAssertTrue(fixture.view.rootView.expandableControlContainerView.isHidden)
        XCTAssertTrue(fixture.view.rootView.substrateDerivationPathField.isHidden)
        XCTAssertTrue(fixture.view.rootView.ethereumDerivationPathField.isHidden)
        XCTAssertFalse(fixture.view.rootView.textViewContainer.isHidden)
        try fixture.enterSourceAndName()
        XCTAssertTrue(fixture.view.rootView.nextButton.isEnabled)
        verify(fixture.interactor, never()).importMetaAccount(request: any())
        verify(fixture.interactor, never()).createMnemonicFromString(any())
    }
}
