import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class ImportUIActionContractTests: XCTestCase {
    func testContinueAccessibilityActionRequiresEnabledFormAndRoutesOnce() throws {
        let fixture = try ImportUIFixture()
        fixture.bindTextSource()
        XCTAssertFalse(fixture.root.nextButton.accessibilityActivate())
        XCTAssertEqual(fixture.output.actions, ["setup"])
        fixture.bindTextSource("one two", name: "Wallet")
        XCTAssertTrue(fixture.root.nextButton.accessibilityActivate())
        XCTAssertEqual(fixture.output.actions, ["setup", "proceed"])
    }

    func testUploadControlForwardsItsPublicTouchEvent() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setSource(type: .keystore, chainType: .substrate, selectable: true)
        fixture.root.uploadView.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.actions, ["setup", "upload"])
    }

    func testSourcePickerOpensOnlyWhenActivatedAndCompletionClosesIt() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setSource(type: .mnemonic, chainType: .both, selectable: true)
        let control = fixture.root.sourceTypeView.actionControl
        control.sendActions(for: .touchUpInside)
        XCTAssertTrue(control.isActivated)
        XCTAssertEqual(fixture.output.actions, ["setup", "source"])
        control.sendActions(for: .touchUpInside)
        XCTAssertFalse(control.isActivated)
        XCTAssertEqual(fixture.output.actions, ["setup", "source"])
        control.sendActions(for: .touchUpInside)
        fixture.view.didCompleteSourceTypeSelection()
        XCTAssertFalse(control.isActivated)
        XCTAssertEqual(fixture.output.actions, ["setup", "source", "source"])
    }

    func testCryptoPickerActivationAndCompletionDoNotTriggerAnotherSelection() throws {
        let fixture = try ImportUIFixture()
        let control = fixture.root.substrateCryptoTypeView.actionControl
        control.sendActions(for: .touchUpInside)
        XCTAssertTrue(control.isActivated)
        fixture.view.didCompleteCryptoTypeSelection()
        XCTAssertFalse(control.isActivated)
        XCTAssertEqual(fixture.output.actions, ["setup", "crypto"])
        control.sendActions(for: .valueChanged)
        XCTAssertEqual(fixture.output.actions, ["setup", "crypto"])
    }

    func testSourceSelectionCompletionClearsVisibleValidationError() throws {
        let fixture = try ImportUIFixture()
        fixture.view.didChangeState(.error(text: "Invalid source"))
        XCTAssertFalse(fixture.root.textViewWrapper.errorContainer.isHidden)
        XCTAssertEqual(fixture.root.textViewWrapper.errorLabel.text, "Invalid source")
        fixture.view.didCompleteSourceTypeSelection()
        XCTAssertTrue(fixture.root.textViewWrapper.errorContainer.isHidden)
        XCTAssertNil(fixture.root.textViewWrapper.errorLabel.text)
        fixture.view.didChangeState(.error(text: "Another error"))
        fixture.view.didChangeState(.normal)
        XCTAssertTrue(fixture.root.textViewWrapper.errorContainer.isHidden)
    }

    func testAdvancedControlTogglesVisibleContentThroughItsTouchEvent() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setSource(type: .mnemonic, chainType: .both, selectable: true)
        fixture.root.expandableControl.sendActions(for: .touchUpInside)
        XCTAssertTrue(fixture.root.expandableControl.isActivated)
        XCTAssertFalse(fixture.root.advancedContainerView.isHidden)
        fixture.root.expandableControl.sendActions(for: .touchUpInside)
        XCTAssertFalse(fixture.root.expandableControl.isActivated)
        XCTAssertTrue(fixture.root.advancedContainerView.isHidden)
        XCTAssertEqual(fixture.output.actions, ["setup"])
    }
}
