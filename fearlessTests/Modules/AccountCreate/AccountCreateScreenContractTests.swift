import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

final class AccountCreateScreenContractTests: XCTestCase {
    func testWalletScreenLoadsPresenterOnceAndShowsWalletActions() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.setups, 1)
        XCTAssertEqual(f.screen.title, R.string.localizable.accountCreateTitle(preferredLanguages: ["en"]))
        XCTAssertEqual(f.layout.nextButton.imageWithTitleView?.title, R.string.localizable.accountConfirmationTitle(preferredLanguages: ["en"]))
        XCTAssertTrue(f.layout.buttonVStackView.arrangedSubviews.contains { $0 === f.layout.backupButton })
        XCTAssertEqual(f.output.proceeds, 0)
        XCTAssertEqual(f.output.backups, 0)
    }

    func testBackupScreenShowsContinueWithoutAnotherBackupAction() throws {
        let f = try AccountCreateScreenFixture(flow: .backup)
        XCTAssertEqual(f.screen.title, R.string.localizable.backupMnemonicTitle(preferredLanguages: ["en"]))
        XCTAssertEqual(f.layout.nextButton.imageWithTitleView?.title, R.string.localizable.commonContinue(preferredLanguages: ["en"]))
        XCTAssertFalse(f.layout.buttonVStackView.arrangedSubviews.contains { $0 === f.layout.backupButton })
        let advanced = try XCTUnwrap(f.descendants(ExpandableActionControl.self).first)
        XCTAssertTrue(advanced.isHidden)
    }

    func testNativeContinueForwardsOneIntentWithoutReplacingFlow() throws {
        let f = try AccountCreateScreenFixture()
        f.layout.nextButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.proceeds, 1)
        XCTAssertEqual(f.output.replacedFlows, 0)
        XCTAssertEqual(f.output.backups, 0)
    }

    func testNativeBackupButtonForwardsOnlyBackupIntent() throws {
        let f = try AccountCreateScreenFixture()
        f.layout.backupButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.backups, 1)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testNativeInfoButtonHasLocalizedAccessibilityAndForwardsIntent() throws {
        let f = try AccountCreateScreenFixture()
        let button = try XCTUnwrap(f.screen.navigationItem.rightBarButtonItem?.customView as? UIButton)
        XCTAssertEqual(button.accessibilityLabel, R.string.localizable.commonInfo(preferredLanguages: ["en"]))
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.infos, 1)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testSubstrateModeShowsOnlySubstrateFields() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.set(chainType: .substrate)
        XCTAssertFalse(f.layout.substrateDerivationPathField.isHidden)
        XCTAssertFalse(f.layout.substrateDerivationPathLabel.isHidden)
        XCTAssertFalse(f.layout.substrateDerivationPathImage.isHidden)
        XCTAssertFalse(f.layout.substrateCryptoTypeView.isHidden)
        XCTAssertTrue(f.layout.ethereumDerivationPathField.isHidden)
        XCTAssertTrue(f.layout.ethereumCryptoTypeView.isHidden)
    }

    func testEthereumModeShowsOnlyEthereumFields() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.set(chainType: .ethereum)
        XCTAssertTrue(f.layout.substrateDerivationPathField.isHidden)
        XCTAssertTrue(f.layout.substrateCryptoTypeView.isHidden)
        XCTAssertFalse(f.layout.ethereumDerivationPathField.isHidden)
        XCTAssertFalse(f.layout.ethereumDerivationPathLabel.isHidden)
        XCTAssertFalse(f.layout.ethereumDerivationPathImage.isHidden)
        XCTAssertFalse(f.layout.ethereumCryptoTypeView.isHidden)
    }

    func testBothModeRestoresBothFieldGroupsAfterSingleChainMode() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.set(chainType: .ethereum)
        f.screen.set(chainType: .both)
        for view in [f.layout.substrateDerivationPathField, f.layout.ethereumDerivationPathField,
                     f.layout.substrateDerivationPathLabel, f.layout.ethereumDerivationPathLabel,
                     f.layout.substrateCryptoTypeView, f.layout.ethereumCryptoTypeView] as [UIView] {
            XCTAssertFalse(view.isHidden)
        }
    }

    func testUniversalModeHidesBothManualDerivationGroups() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.set(chainType: .both)
        f.screen.set(chainType: .universal)
        for view in [f.layout.substrateDerivationPathField, f.layout.ethereumDerivationPathField,
                     f.layout.substrateDerivationPathLabel, f.layout.ethereumDerivationPathLabel,
                     f.layout.substrateCryptoTypeView, f.layout.ethereumCryptoTypeView] as [UIView] {
            XCTAssertTrue(view.isHidden)
        }
    }

    func testModelBindingPreservesIndependentPathsAndLocalizedHints() throws {
        let f = try AccountCreateScreenFixture()
        f.bind()
        XCTAssertEqual(f.layout.substrateDerivationPathField.text, "//synthetic-substrate")
        XCTAssertEqual(f.layout.ethereumDerivationPathField.text, "synthetic-ethereum-path")
        XCTAssertEqual(f.layout.substrateDerivationPathLabel.text, R.string.localizable.example("//example", preferredLanguages: ["en"]))
        XCTAssertEqual(f.layout.ethereumDerivationPathLabel.text, R.string.localizable.example("ethereum-example", preferredLanguages: ["en"]))
        XCTAssertTrue(f.layout.substrateDerivationPathField.delegate === f.screen)
        XCTAssertTrue(f.layout.ethereumDerivationPathField.delegate === f.screen)
    }

    func testSubstrateEditChangesOnlyItsOwnInputModel() throws {
        let f = try AccountCreateScreenFixture()
        f.bind()
        XCTAssertTrue(f.replace(f.layout.substrateDerivationPathField, with: "//replacement"))
        XCTAssertEqual(f.substrate.value, "//replacement")
        XCTAssertEqual(f.ethereum.value, "synthetic-ethereum-path")
        XCTAssertEqual(f.output.substrateValidations, 0)
    }

    func testEthereumEditChangesOnlyItsOwnInputModel() throws {
        let f = try AccountCreateScreenFixture()
        f.bind()
        XCTAssertTrue(f.replace(f.layout.ethereumDerivationPathField, with: "replacement-path"))
        XCTAssertEqual(f.ethereum.value, "replacement-path")
        XCTAssertEqual(f.substrate.value, "//synthetic-substrate")
        XCTAssertEqual(f.output.ethereumValidations, 0)
    }

    func testRejectedSubstrateEditRestoresAcceptedModelText() throws {
        let f = try AccountCreateScreenFixture()
        let handler = InputHandler(value: "123", validCharacterSet: .decimalDigits)
        f.screen.bind(substrateViewModel: InputViewModel(inputHandler: handler))
        f.layout.substrateDerivationPathField.text = "999"
        XCTAssertFalse(f.replace(f.layout.substrateDerivationPathField, with: "12x"))
        XCTAssertEqual(f.layout.substrateDerivationPathField.text, "123")
        XCTAssertEqual(handler.value, "123")
    }

    func testRejectedEthereumEditRestoresAcceptedModelText() throws {
        let f = try AccountCreateScreenFixture()
        let handler = InputHandler(value: "456", validCharacterSet: .decimalDigits)
        f.screen.bind(ethereumViewModel: InputViewModel(inputHandler: handler))
        f.layout.ethereumDerivationPathField.text = "999"
        XCTAssertFalse(f.replace(f.layout.ethereumDerivationPathField, with: "45x"))
        XCTAssertEqual(f.layout.ethereumDerivationPathField.text, "456")
        XCTAssertEqual(handler.value, "456")
    }

    func testUnrelatedTextFieldDoesNotChangeEitherBoundPath() throws {
        let f = try AccountCreateScreenFixture()
        f.bind()
        XCTAssertTrue(f.replace(UITextField(), with: "unrelated"))
        XCTAssertEqual(f.substrate.value, "//synthetic-substrate")
        XCTAssertEqual(f.ethereum.value, "synthetic-ethereum-path")
    }

    func testEndingSubstrateEditingValidatesOnlySubstrate() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.textFieldDidEndEditing(f.layout.substrateDerivationPathField)
        XCTAssertEqual(f.output.substrateValidations, 1)
        XCTAssertEqual(f.output.ethereumValidations, 0)
    }

    func testEndingEthereumEditingValidatesOnlyEthereum() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.textFieldDidEndEditing(f.layout.ethereumDerivationPathField)
        XCTAssertEqual(f.output.ethereumValidations, 1)
        XCTAssertEqual(f.output.substrateValidations, 0)
    }

    func testReturningFromSubstrateValidatesWithoutProceeding() throws {
        let f = try AccountCreateScreenFixture()
        XCTAssertFalse(f.screen.textFieldShouldReturn(f.layout.substrateDerivationPathField))
        XCTAssertEqual(f.output.substrateValidations, 1)
        XCTAssertEqual(f.output.ethereumValidations, 0)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testReturningFromEthereumValidatesWithoutProceeding() throws {
        let f = try AccountCreateScreenFixture()
        XCTAssertFalse(f.screen.textFieldShouldReturn(f.layout.ethereumDerivationPathField))
        XCTAssertEqual(f.output.ethereumValidations, 1)
        XCTAssertEqual(f.output.substrateValidations, 0)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testUnrelatedEditingAndReturnDoNotValidateEitherPath() throws {
        let f = try AccountCreateScreenFixture()
        let field = UITextField()
        f.screen.textFieldDidEndEditing(field)
        XCTAssertFalse(f.screen.textFieldShouldReturn(field))
        XCTAssertEqual(f.output.substrateValidations, 0)
        XCTAssertEqual(f.output.ethereumValidations, 0)
    }

    func testCryptoSelectionDisplaysBothTitleAndSubtitle() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.setSelectedSubstrateCrypto(model: SelectableViewModel(underlyingViewModel: TitleWithSubtitleViewModel(title: "Synthetic", subtitle: "choice"), selectable: true))
        f.screen.setEthereumCrypto(model: TitleWithSubtitleViewModel(title: "Ethereum", subtitle: "display"))
        XCTAssertEqual(f.layout.substrateCryptoTypeView.actionControl.contentView.subtitleLabelView.text, "Synthetic | choice")
        XCTAssertEqual(f.layout.ethereumCryptoTypeView.actionControl.contentView.subtitleLabelView.text, "Ethereum | display")
    }

    func testInactiveCryptoControlDoesNotRequestSelection() throws {
        let f = try AccountCreateScreenFixture()
        f.layout.substrateCryptoTypeView.actionControl.sendActions(for: .valueChanged)
        XCTAssertEqual(f.output.selections, 0)
    }

    func testActiveCryptoControlRequestsSelectionAndCompletionClosesIt() throws {
        let f = try AccountCreateScreenFixture()
        let control = f.layout.substrateCryptoTypeView.actionControl
        control.activate(animated: false)
        control.sendActions(for: .valueChanged)
        XCTAssertEqual(f.output.selections, 1)
        f.screen.didCompleteCryptoTypeSelection()
        XCTAssertFalse(control.isActivated)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testSubstrateValidationStatusDoesNotChangeEthereumIcon() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.didValidateEthereumDerivationPath(.warning)
        let unchanged = f.layout.ethereumDerivationPathImage.image
        for status: FieldStatus in [.valid, .invalid, .warning, .none] {
            f.screen.didValidateSubstrateDerivationPath(status)
            XCTAssertEqual(f.layout.substrateDerivationPathImage.image, status.icon)
            XCTAssertEqual(f.layout.ethereumDerivationPathImage.image, unchanged)
        }
    }

    func testEthereumValidationStatusDoesNotChangeSubstrateIcon() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.didValidateSubstrateDerivationPath(.valid)
        let unchanged = f.layout.substrateDerivationPathImage.image
        for status: FieldStatus in [.warning, .invalid, .valid, .none] {
            f.screen.didValidateEthereumDerivationPath(status)
            XCTAssertEqual(f.layout.ethereumDerivationPathImage.image, status.icon)
            XCTAssertEqual(f.layout.substrateDerivationPathImage.image, unchanged)
        }
    }

    func testRepeatedSyntheticMnemonicBindingReusesOneDisplay() throws {
        let f = try AccountCreateScreenFixture()
        f.screen.set(mnemonic: (1 ... 12).map { "synthetic-first-\($0)" })
        let original = try XCTUnwrap(f.layout.mnemonicView)
        let words = (1 ... 12).map { "synthetic-second-\($0)" }
        f.screen.set(mnemonic: words)
        XCTAssertTrue(f.layout.mnemonicView === original)
        XCTAssertEqual(f.descendants(MnemonicDisplayView.self).count, 1)
        XCTAssertEqual(f.descendants(UILabel.self).compactMap(\.text).filter { $0.hasPrefix("synthetic-") }, words)
        XCTAssertEqual(f.output.proceeds, 0)
    }

    func testLocalizationBeforeLoadingDoesNotCreateView() throws {
        let f = try AccountCreateScreenFixture(load: false)
        f.screen.applyLocalization()
        XCTAssertFalse(f.screen.isViewLoaded)
        XCTAssertEqual(f.output.setups, 0)
    }

    func testLocalizationAfterLoadingPreservesInputsAndPresenterSetupCount() throws {
        let f = try AccountCreateScreenFixture()
        f.bind()
        f.screen.applyLocalization()
        XCTAssertEqual(f.layout.locale.identifier, f.locale.selectedLocale.identifier)
        XCTAssertEqual(f.layout.substrateDerivationPathField.text, "//synthetic-substrate")
        XCTAssertEqual(f.layout.ethereumDerivationPathField.text, "synthetic-ethereum-path")
        XCTAssertEqual(f.output.setups, 1)
    }

    func testKeyboardLayoutStartsOnlyAfterFirstLayout() throws {
        let f = try AccountCreateScreenFixture()
        XCTAssertFalse(f.screen.shouldApplyKeyboardFrame)
        XCTAssertNotNil(f.screen.target)
        f.screen.viewDidLayoutSubviews()
        XCTAssertTrue(f.screen.shouldApplyKeyboardFrame)
        let expectedOffset: CGFloat = FWAppearance.accountCreateRestyled ? 0 : UIConstants.bigOffset
        XCTAssertEqual(f.screen.offsetFromKeyboardWithInset(0), expectedOffset)
        XCTAssertEqual(f.screen.offsetFromKeyboardWithInset(34), expectedOffset)
    }
}
