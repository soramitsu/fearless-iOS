import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ImportUIBindingContractTests: XCTestCase {
    func testLoadRegistersDelegatesAndSetsUpPresenterExactlyOnce() throws {
        let fixture = try ImportUIFixture(load: false)
        XCTAssertFalse(fixture.view.isViewLoaded)
        XCTAssertTrue(fixture.output.actions.isEmpty)
        fixture.view.loadViewIfNeeded()
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.output.actions, ["setup"])
        XCTAssertTrue(fixture.root.textView.delegate === fixture.view)
        XCTAssertTrue(fixture.root.usernameTextField.animatedInputField.delegate === fixture.view)
        XCTAssertTrue(fixture.root.passwordTextField.animatedInputField.delegate === fixture.view)
        XCTAssertTrue(fixture.root.substrateDerivationPathField.delegate === fixture.view)
        XCTAssertTrue(fixture.root.ethereumDerivationPathField.delegate === fixture.view)
    }

    func testMnemonicShowsTextAndAnInitiallyCollapsedAdvancedSection() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setSource(type: .mnemonic, chainType: .both, selectable: true)
        XCTAssertFalse(fixture.root.textViewContainer.isHidden)
        XCTAssertTrue(fixture.root.passwordContainerView.isHidden)
        XCTAssertTrue(fixture.root.uploadViewContainer.isHidden)
        XCTAssertFalse(fixture.root.expandableControlContainerView.isHidden)
        XCTAssertTrue(fixture.root.advancedContainerView.isHidden)
        XCTAssertFalse(fixture.root.expandableControl.isActivated)
        XCTAssertTrue(fixture.root.sourceTypeView.actionControl.isUserInteractionEnabled)
    }

    func testLegacyTonAndUniversalMnemonicDoNotExposeUnrelatedDerivationOptions() throws {
        let fixture = try ImportUIFixture()
        for source: AccountImportSource in [.legacyTonMnemonic, .mnemonic] {
            fixture.view.setSource(type: source, chainType: .universal, selectable: false)
            XCTAssertFalse(fixture.root.textViewContainer.isHidden)
            XCTAssertTrue(fixture.root.expandableControlContainerView.isHidden)
            XCTAssertTrue(fixture.root.advancedContainerView.isHidden)
            XCTAssertFalse(fixture.root.sourceTypeView.actionControl.isUserInteractionEnabled)
        }
    }

    func testRawSeedOffersAdvancedOptionsOnlyForSubstrateContainingModes() throws {
        let fixture = try ImportUIFixture()
        for (chain, advanced): (AccountCreateChainType, Bool) in [
            (.substrate, true), (.both, true), (.ethereum, false), (.universal, false)
        ] {
            fixture.view.setSource(type: .seed, chainType: chain, selectable: true)
            XCTAssertEqual(fixture.root.expandableControlContainerView.isHidden, !advanced)
            XCTAssertFalse(fixture.root.textViewContainer.isHidden)
            XCTAssertTrue(fixture.root.passwordContainerView.isHidden)
            XCTAssertTrue(fixture.root.uploadViewContainer.isHidden)
        }
    }

    func testKeystoreSelectionClearsOldDisplayedTextWarningAndExpandedState() throws {
        let fixture = try ImportUIFixture()
        fixture.showAdvanced()
        fixture.root.textView.text = "old source"
        fixture.root.passwordTextField.text = "old password"
        fixture.view.setUploadWarning(message: "Wrong network")
        fixture.view.setSource(type: .keystore, chainType: .substrate, selectable: true)
        XCTAssertTrue(fixture.root.textViewContainer.isHidden)
        XCTAssertFalse(fixture.root.passwordContainerView.isHidden)
        XCTAssertFalse(fixture.root.uploadViewContainer.isHidden)
        XCTAssertTrue(fixture.root.textView.text.isEmpty)
        XCTAssertTrue(fixture.root.passwordTextField.text?.isEmpty ?? true)
        XCTAssertTrue(fixture.root.warningContainerView.isHidden)
        XCTAssertTrue(fixture.root.advancedContainerView.isHidden)
        XCTAssertFalse(fixture.root.expandableControl.isActivated)
    }

    func testChainModeUpdatesEachDerivationFieldLabelAndCryptoControlTogether() throws {
        let fixture = try ImportUIFixture()
        for (chain, visible): (AccountCreateChainType, (Bool, Bool)) in [
            (.both, (true, true)), (.substrate, (true, false)),
            (.ethereum, (false, true)), (.universal, (false, false))
        ] {
            fixture.view.show(chainType: chain)
            let substrateViews: [UIView] = [fixture.root.substrateDerivationPathField,
                                            fixture.root.substrateDerivationPathImage,
                                            fixture.root.substrateDerivationPathLabel,
                                            fixture.root.substrateCryptoTypeView]
            let ethereumViews: [UIView] = [fixture.root.ethereumDerivationPathField,
                                           fixture.root.ethereumDerivationPathImage,
                                           fixture.root.ethereumDerivationPathLabel,
                                           fixture.root.ethereumCryptoTypeView]
            XCTAssertTrue(substrateViews.allSatisfy { $0.isHidden == !visible.0 })
            XCTAssertTrue(ethereumViews.allSatisfy { $0.isHidden == !visible.1 })
        }
    }

    func testPresetNameIsReadOnlyAndHiddenNameIncludesItsFooter() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setName(viewModel: fixture.model("Existing wallet"), visible: false)
        XCTAssertEqual(fixture.root.usernameTextField.text, "Existing wallet")
        XCTAssertFalse(fixture.root.usernameTextField.isUserInteractionEnabled)
        XCTAssertTrue(fixture.root.usernameTextFieldContainer.isHidden)
        XCTAssertTrue(fixture.root.usernameLabelContainer.isHidden)
        fixture.view.setName(viewModel: fixture.model(), visible: true)
        XCTAssertTrue(fixture.root.usernameTextField.isUserInteractionEnabled)
        XCTAssertFalse(fixture.root.usernameTextFieldContainer.isHidden)
        XCTAssertFalse(fixture.root.usernameLabelContainer.isHidden)
        XCTAssertFalse(fixture.root.nextButton.isEnabled)
    }

    func testSourcePlaceholderUsesNormalizedEmptinessForContinueGating() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setSource(type: .mnemonic, chainType: .both, selectable: true)
        let handler = InputHandler(value: " \n\t ", normalizer: MnemonicTextNormalizer())
        fixture.view.setSource(viewModel: InputViewModel(inputHandler: handler, placeholder: "Enter words"))
        fixture.view.setName(viewModel: fixture.model("Wallet"), visible: true)
        XCTAssertEqual(fixture.root.textView.text, " \n\t ")
        XCTAssertEqual(fixture.root.textPlaceholderLabel.text, "Enter words")
        XCTAssertTrue(fixture.root.textPlaceholderLabel.isHidden)
        XCTAssertFalse(fixture.root.nextButton.isEnabled)
        handler.changeValue(to: "one two")
        fixture.view.setSource(viewModel: InputViewModel(inputHandler: handler, placeholder: "Enter words"))
        XCTAssertTrue(fixture.root.nextButton.isEnabled)
    }

    func testUploadBindingShowsNormalizedPayloadAndRestoresHintWhenEmpty() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setSource(type: .keystore, chainType: .ethereum, selectable: true)
        let handler = InputHandler(value: "  imported.json  ", normalizer: MnemonicTextNormalizer())
        fixture.view.setSource(viewModel: InputViewModel(inputHandler: handler))
        XCTAssertEqual(fixture.root.uploadView.subtitle, "imported.json")
        XCTAssertEqual(fixture.root.uploadView.subtitleLabel?.textColor, R.color.colorWhite())
        handler.clearValue()
        fixture.view.setSource(viewModel: InputViewModel(inputHandler: handler))
        XCTAssertEqual(
            fixture.root.uploadView.subtitle,
            R.string.localizable.recoverJsonHint(preferredLanguages: ["en"])
        )
        XCTAssertEqual(fixture.root.uploadView.subtitleLabel?.textColor, R.color.colorLightGray())
        XCTAssertFalse(fixture.root.nextButton.isEnabled)
    }

    func testChainAndCryptoBindingsRenderTheirIdentityAndSelectionAvailability() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setUniqueChain(viewModel: UniqueChainViewModel(text: "Local chain", icon: nil))
        XCTAssertFalse(fixture.root.chainViewContainer.isHidden)
        XCTAssertEqual(fixture.root.chainView.actionControl.contentView.subtitleLabelView.text, "Local chain")
        XCTAssertFalse(fixture.root.chainView.actionControl.isUserInteractionEnabled)
        for selectable in [false, true] {
            fixture.view.setSelectedCrypto(model: SelectableViewModel(
                underlyingViewModel: TitleWithSubtitleViewModel(title: "Crypto", subtitle: "Description"),
                selectable: selectable
            ))
            XCTAssertEqual(
                fixture.root.substrateCryptoTypeView.actionControl.contentView.subtitleLabelView.text,
                "Crypto | Description"
            )
            XCTAssertEqual(fixture.root.substrateCryptoTypeView.actionControl.isUserInteractionEnabled, selectable)
        }
    }

    func testOptionalDerivationBindingsPreserveValuesExamplesAndValidationImages() throws {
        let fixture = try ImportUIFixture()
        fixture.view.bind(substrateViewModel: fixture.model("//5", required: false, placeholder: "//example"))
        fixture.view.bind(ethereumViewModel: fixture.model("/44/60", required: false, placeholder: "/44/60/0"))
        XCTAssertEqual(fixture.root.substrateDerivationPathField.text, "//5")
        XCTAssertEqual(fixture.root.ethereumDerivationPathField.text, "/44/60")
        XCTAssertTrue(fixture.root.substrateDerivationPathLabel.text?.contains("//example") == true)
        XCTAssertTrue(fixture.root.ethereumDerivationPathLabel.text?.contains("/44/60/0") == true)
        XCTAssertFalse(fixture.root.substrateDerivationPathField.attributedPlaceholder?.string.isEmpty ?? true)
        XCTAssertFalse(fixture.root.ethereumDerivationPathField.attributedPlaceholder?.string.isEmpty ?? true)
        for status: FieldStatus in [.valid, .invalid, .warning, .none] {
            fixture.view.didValidateSubstrateDerivationPath(status)
            fixture.view.didValidateEthereumDerivationPath(status)
            XCTAssertEqual(fixture.root.substrateDerivationPathImage.image, status.icon)
            XCTAssertEqual(fixture.root.ethereumDerivationPathImage.image, status.icon)
        }
    }
}
