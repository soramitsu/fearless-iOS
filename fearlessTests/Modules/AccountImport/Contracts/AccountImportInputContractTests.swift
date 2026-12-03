import XCTest
import SoraFoundation
import SSFModels
import UIKit
@testable import fearless

final class AccountImportInputContractTests: XCTestCase {
    func testSelectionBeforeMetadataDoesNotPresentPickers() {
        let fixture = AccountImportContractFixture(deliverMetadata: false)
        fixture.presenter.selectSourceType(); fixture.presenter.selectCryptoType()
        XCTAssertTrue(fixture.wireframe.sourceSelections.isEmpty)
        XCTAssertTrue(fixture.wireframe.cryptoSelections.isEmpty)
    }

    func testPickersExposeAvailableOptionsAndCurrentSelection() throws {
        let fixture = AccountImportContractFixture(source: .seed, crypto: .ed25519)
        fixture.presenter.selectSourceType(); fixture.presenter.selectCryptoType()
        let source = try XCTUnwrap(fixture.wireframe.sourceSelections.first)
        let crypto = try XCTUnwrap(fixture.wireframe.cryptoSelections.first)
        XCTAssertEqual(source.options, [.mnemonic, .seed, .keystore, .legacyTonMnemonic])
        XCTAssertEqual(source.selected, .seed)
        XCTAssertEqual(source.context as? NSString, AccountImportContext.sourceType.rawValue as NSString)
        XCTAssertEqual(crypto.options, [.sr25519, .ed25519, .ecdsa]); XCTAssertEqual(crypto.selected, .ed25519)
        XCTAssertEqual(crypto.context as? NSString, AccountImportContext.cryptoType.rawValue as NSString)
    }

    func testSourceSelectionReplacesInputAndResetsCryptoToMetadataDefault() {
        let fixture = AccountImportContractFixture()
        fixture.fill()
        fixture.presenter.modalPickerDidSelectModelAtIndex(
            1,
            context: AccountImportContext.cryptoType.rawValue as NSString
        )
        XCTAssertEqual(fixture.presenter.selectedCryptoType, .ed25519)
        fixture.presenter.modalPickerDidSelectModelAtIndex(
            2,
            context: AccountImportContext.sourceType.rawValue as NSString
        )
        XCTAssertEqual(fixture.presenter.selectedSourceType, .keystore)
        XCTAssertEqual(fixture.presenter.selectedCryptoType, .sr25519)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, "")
        XCTAssertNotNil(fixture.presenter.passwordViewModel)
        XCTAssertNil(fixture.presenter.substrateDerivationPathViewModel)
        XCTAssertNil(fixture.presenter.ethereumDerivationPathViewModel)
        XCTAssertEqual(fixture.view.sourceSelectionsCompleted, 1)
        XCTAssertEqual(fixture.view.cryptoSelectionsCompleted, 1)
    }

    func testCancellingPickersPreservesInputsAndSelectedTypes() {
        let fixture = AccountImportContractFixture()
        fixture.fill()
        fixture.presenter.modalPickerDidCancel(context: AccountImportContext.sourceType.rawValue as NSString)
        fixture.presenter.modalPickerDidCancel(context: AccountImportContext.cryptoType.rawValue as NSString)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, accountImportContractPhrase)
        XCTAssertEqual(fixture.presenter.selectedSourceType, .mnemonic)
        XCTAssertEqual(fixture.presenter.selectedCryptoType, .sr25519)
        XCTAssertEqual(fixture.view.sourceSelectionsCompleted, 1)
        XCTAssertEqual(fixture.view.cryptoSelectionsCompleted, 1)
    }

    func testUnknownPickerContextDoesNotChangeSelection() {
        let fixture = AccountImportContractFixture()
        fixture.presenter.modalPickerDidSelectModelAtIndex(1, context: "unrelated" as NSString)
        fixture.presenter.modalPickerDidCancel(context: nil)
        XCTAssertEqual(fixture.presenter.selectedSourceType, .mnemonic)
        XCTAssertEqual(fixture.presenter.selectedCryptoType, .sr25519)
        XCTAssertEqual(fixture.view.sourceSelectionsCompleted, 0)
        XCTAssertEqual(fixture.view.cryptoSelectionsCompleted, 0)
    }

    func testEthereumStepFiltersNativeTonSourceFromMetadata() {
        let fixture = AccountImportContractFixture(
            source: .legacyTonMnemonic,
            flow: .wallet(step: .ethereum(data: AccountImportContractFixture.previous(source: .seed)))
        )
        XCTAssertEqual(fixture.presenter.metadata?.availableSources, [.mnemonic, .seed, .keystore])
        XCTAssertEqual(fixture.presenter.metadata?.defaultSource, .mnemonic)
    }

    func testEthereumKeystoreIsRejectedOnSubstrateStepWithoutReplacingInput() {
        let fixture = AccountImportContractFixture()
        fixture.fill()
        fixture.presenter.didSuggestKeystore(
            text: "{\"ethereum\":true}",
            preferredInfo: MetaAccountImportPreferredInfo(
                username: "Other wallet",
                cryptoType: .ecdsa,
                isEthereum: true
            )
        )
        XCTAssertEqual(fixture.wireframe.sheets.count, 1)
        XCTAssertEqual(fixture.presenter.selectedSourceType, .mnemonic)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, accountImportContractPhrase)
    }

    func testAcceptedKeystoreSuggestionProvidesNameAndLocksKnownCrypto() {
        let fixture = AccountImportContractFixture(crypto: .ed25519)
        fixture.presenter.didSuggestKeystore(
            text: "{\"fixture\":true}",
            preferredInfo: MetaAccountImportPreferredInfo(
                username: "Imported JSON",
                cryptoType: .ed25519,
                isEthereum: false
            )
        )
        XCTAssertEqual(fixture.presenter.selectedSourceType, .keystore)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, "{\"fixture\":true}")
        XCTAssertEqual(fixture.presenter.usernameViewModel?.inputHandler.value, "Imported JSON")
        XCTAssertEqual(fixture.view.selectedCryptos.last?.selectable, false)
        XCTAssertNotNil(fixture.presenter.passwordViewModel)
    }

    /// Regression hypothesis: preferred crypto locks the selector, but the presenter
    /// currently keeps its metadata default rather than adopting the keystore type.
    func testKeystoreSuggestionAdoptsItsKnownCryptoType() throws {
        let fixture = AccountImportContractFixture(crypto: .sr25519)
        fixture.presenter.didSuggestKeystore(
            text: "{\"fixture\":true}",
            preferredInfo: MetaAccountImportPreferredInfo(
                username: "Imported JSON",
                cryptoType: .ed25519,
                isEthereum: false
            )
        )
        fixture.presenter.passwordViewModel?.inputHandler.changeValue(to: "fixture password")
        fixture.presenter.proceed()
        try fixture.chooseAction(1)
        XCTAssertEqual(fixture.presenter.selectedCryptoType, .ed25519)
        XCTAssertEqual(fixture.interactor.metaRequests.first?.cryptoType, .ed25519)
    }

    func testKeystoreWithoutPreferredInfoKeepsCryptoSelectable() {
        let fixture = AccountImportContractFixture()
        fixture.presenter.didSuggestKeystore(text: "{\"fixture\":true}", preferredInfo: nil)
        XCTAssertEqual(fixture.presenter.selectedSourceType, .keystore)
        XCTAssertEqual(fixture.view.selectedCryptos.last?.selectable, true)
    }

    func testMalformedKeystoreMetadataReportsErrorWithoutChangingSource() {
        let fixture = AccountImportContractFixture()
        fixture.fill(); fixture.presenter.didFailToDeriveMetadataFromKeystore()
        XCTAssertEqual(fixture.wireframe.errors.count, 1)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, accountImportContractPhrase)
        XCTAssertEqual(fixture.presenter.selectedSourceType, .mnemonic)
    }

    func testInvalidSeedStopsBeforeConfirmationAndImport() {
        let fixture = AccountImportContractFixture(source: .seed)
        fixture.fill(source: "0xnot-a-seed"); fixture.presenter.proceed()
        XCTAssertEqual(fixture.wireframe.errors.count, 1)
        XCTAssertTrue(fixture.wireframe.sheets.isEmpty)
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
    }

    func testInvalidJsonStopsBeforeConfirmationAndImport() {
        let fixture = AccountImportContractFixture(source: .keystore)
        fixture.fill(source: "{broken"); fixture.presenter.proceed()
        XCTAssertEqual(fixture.wireframe.errors.count, 1)
        XCTAssertTrue(fixture.wireframe.sheets.isEmpty)
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
    }

    func testMnemonicWithInvalidCharactersStopsBeforeParser() {
        let fixture = AccountImportContractFixture()
        fixture.fill(source: accountImportContractPhrase + " !"); fixture.presenter.proceed()
        XCTAssertEqual(fixture.wireframe.errors.count, 1)
        XCTAssertTrue(fixture.interactor.parsedPhrases.isEmpty)
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
    }

    func testMnemonicBeyondTwentyFourWordsStopsBeforeParser() {
        let fixture = AccountImportContractFixture()
        fixture.fill(source: Array(repeating: "abandon", count: 25).joined(separator: " "))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.wireframe.errors.count, 1)
        XCTAssertTrue(fixture.interactor.parsedPhrases.isEmpty)
    }

    func testSubstratePathValidationDistinguishesEmptyValidAndInvalid() {
        let fixture = AccountImportContractFixture(crypto: .ed25519)
        fixture.presenter.validateSubstrateDerivationPath()
        XCTAssertEqual(fixture.view.substrateStatuses.last, FieldStatus.none)
        fixture.presenter.substrateDerivationPathViewModel?.inputHandler.changeValue(to: "//Alice")
        fixture.presenter.validateSubstrateDerivationPath()
        XCTAssertEqual(fixture.view.substrateStatuses.last, .valid)
        fixture.presenter.substrateDerivationPathViewModel?.inputHandler.changeValue(to: "/Alice")
        fixture.presenter.validateSubstrateDerivationPath()
        XCTAssertEqual(fixture.view.substrateStatuses.last, .invalid)
        XCTAssertEqual(fixture.wireframe.errors.count, 1)
    }

    func testEthereumPathValidationRejectsComponentsLargerThanUInt32() {
        let fixture = AccountImportContractFixture()
        fixture.presenter.validateEthereumDerivationPath()
        XCTAssertEqual(fixture.view.ethereumStatuses.last, FieldStatus.none)
        fixture.presenter.ethereumDerivationPathViewModel?.inputHandler.changeValue(to: "//44//60//0/0/1")
        fixture.presenter.validateEthereumDerivationPath()
        XCTAssertEqual(fixture.view.ethereumStatuses.last, .valid)
        fixture.presenter.ethereumDerivationPathViewModel?.inputHandler.changeValue(to: "//4294967296")
        fixture.presenter.validateEthereumDerivationPath()
        XCTAssertEqual(fixture.view.ethereumStatuses.last, .invalid)
        XCTAssertEqual(fixture.wireframe.errors.count, 1)
    }

    func testInvalidSubstratePathStopsImportBeforeMnemonicParser() {
        let fixture = AccountImportContractFixture(crypto: .ed25519)
        fixture.fill(substrate: "/Alice"); fixture.presenter.proceed()
        XCTAssertEqual(fixture.view.substrateStatuses.last, .invalid)
        XCTAssertTrue(fixture.interactor.parsedPhrases.isEmpty)
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
    }

    func testInvalidEthereumPathStopsImportBeforeMnemonicParser() {
        let fixture = AccountImportContractFixture()
        fixture.fill(ethereum: "invalid"); fixture.presenter.proceed()
        XCTAssertEqual(fixture.view.ethereumStatuses.last, .invalid)
        XCTAssertTrue(fixture.interactor.parsedPhrases.isEmpty)
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
    }

    func testLocalizationBeforeViewSetupDoesNotReplaceInputs() {
        let fixture = AccountImportContractFixture()
        fixture.fill(); fixture.view.isSetup = false
        let bindings = fixture.view.sourceModels.count
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.view.sourceModels.count, bindings)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, accountImportContractPhrase)
    }

    /// Regression hypotheses: localization should update labels while preserving
    /// entered values. Current applySourceType() recreates all handlers empty.
    func testLocalizationPreservesMnemonicNameAndBothDerivationPaths() {
        let fixture = AccountImportContractFixture()
        fixture.fill(); fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, accountImportContractPhrase)
        XCTAssertEqual(fixture.presenter.usernameViewModel?.inputHandler.value, "Restored wallet")
        XCTAssertEqual(fixture.presenter.substrateDerivationPathViewModel?.inputHandler.value, "//Alice")
        XCTAssertEqual(fixture.presenter.ethereumDerivationPathViewModel?.inputHandler.value, "//44//60//0/0/1")
    }

    func testLocalizationPreservesKeystoreAndPassword() {
        let fixture = AccountImportContractFixture(source: .keystore)
        fixture.fill(source: "{\"fixture\":true}"); fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, "{\"fixture\":true}")
        XCTAssertEqual(fixture.presenter.passwordViewModel?.inputHandler.value, "fixture password")
        XCTAssertEqual(fixture.presenter.usernameViewModel?.inputHandler.value, "Restored wallet")
    }

    func testUploadFileChoiceOpensPickerWithoutReadingPasteboard() throws {
        let fixture = AccountImportContractFixture()
        fixture.presenter.activateUpload()
        let sheet = try XCTUnwrap(fixture.wireframe.sheets.last)
        XCTAssertEqual(sheet.actions.count, 2)
        try fixture.chooseAction(1)
        XCTAssertEqual(fixture.wireframe.filePickerCount, 1)
        XCTAssertTrue(fixture.interactor.keystoreTexts.isEmpty)
    }

    func testLocalizationPreservesKnownKeystoreCryptoLockAndInputHandlers() throws {
        let fixture = AccountImportContractFixture(crypto: .sr25519)
        fixture.presenter.didSuggestKeystore(
            text: "{\"fixture\":true}",
            preferredInfo: MetaAccountImportPreferredInfo(
                username: "Imported JSON", cryptoType: .ed25519, isEthereum: false
            )
        )
        fixture.presenter.passwordViewModel?.inputHandler.changeValue(to: "fixture password")
        let source = try XCTUnwrap(fixture.presenter.sourceViewModel)
        let password = try XCTUnwrap(fixture.presenter.passwordViewModel)
        fixture.presenter.applyLocalization()
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.presenter.selectedCryptoType, .ed25519)
        XCTAssertEqual(fixture.view.selectedCryptos.last?.selectable, false)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, "{\"fixture\":true}")
        XCTAssertEqual(fixture.presenter.passwordViewModel?.inputHandler.value, "fixture password")
        XCTAssertEqual(fixture.presenter.usernameViewModel?.inputHandler.value, "Imported JSON")
        XCTAssertNil(fixture.presenter.substrateDerivationPathViewModel)
        XCTAssertNil(fixture.presenter.ethereumDerivationPathViewModel)
        source.inputHandler.changeValue(to: "{\"updated\":true}")
        password.inputHandler.changeValue(to: "updated password")
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, "{\"updated\":true}")
        XCTAssertEqual(fixture.presenter.passwordViewModel?.inputHandler.value, "updated password")
    }

    func testSwitchingFromLocalizedKeystoreResetsCryptoAndUnlocksSelection() {
        let fixture = AccountImportContractFixture(crypto: .sr25519)
        fixture.presenter.didSuggestKeystore(
            text: "{\"fixture\":true}",
            preferredInfo: MetaAccountImportPreferredInfo(
                username: "Imported JSON", cryptoType: .ed25519, isEthereum: false
            )
        )
        fixture.presenter.applyLocalization()
        fixture.presenter.modalPickerDidSelectModelAtIndex(
            0, context: AccountImportContext.sourceType.rawValue as NSString
        )
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.presenter.selectedSourceType, .mnemonic)
        XCTAssertEqual(fixture.presenter.selectedCryptoType, .sr25519)
        XCTAssertEqual(fixture.view.selectedCryptos.last?.selectable, true)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, "")
        XCTAssertNil(fixture.presenter.passwordViewModel)
    }

    func testLegacyTonSelectionDoesNotRestoreAFormerKeystoreCryptoSelector() {
        let fixture = AccountImportContractFixture(crypto: .sr25519)
        fixture.presenter.didSuggestKeystore(
            text: "{\"fixture\":true}",
            preferredInfo: MetaAccountImportPreferredInfo(
                username: "Imported JSON", cryptoType: .ed25519, isEthereum: false
            )
        )
        fixture.presenter.modalPickerDidSelectModelAtIndex(
            3, context: AccountImportContext.sourceType.rawValue as NSString
        )
        let cryptoBindings = fixture.view.selectedCryptos.count
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.presenter.selectedSourceType, .legacyTonMnemonic)
        XCTAssertEqual(fixture.presenter.selectedCryptoType, .ed25519)
        XCTAssertEqual(fixture.view.selectedCryptos.count, cryptoBindings)
        XCTAssertNil(fixture.presenter.substrateDerivationPathViewModel)
        XCTAssertNil(fixture.presenter.ethereumDerivationPathViewModel)
    }

    func testEthereumKeystoreSuggestionKeepsThePreviousSubstrateCrypto() {
        let fixture = AccountImportContractFixture(
            source: .keystore,
            flow: .wallet(step: .ethereum(data: AccountImportContractFixture.previous(source: .keystore)))
        )
        fixture.presenter.didSuggestKeystore(
            text: "{\"ethereum\":true}",
            preferredInfo: MetaAccountImportPreferredInfo(
                username: "Ethereum JSON", cryptoType: .ecdsa, isEthereum: true
            )
        )
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.presenter.selectedCryptoType, .ed25519)
        XCTAssertEqual(fixture.view.selectedCryptos.last?.selectable, false)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, "{\"ethereum\":true}")
    }

    @MainActor
    func testLocalizationKeepsEditedNameAndPasswordFieldsEditable() throws {
        let fixture = AccountImportContractFixture(source: .keystore)
        let metadata = try XCTUnwrap(fixture.presenter.metadata)
        let controller = AccountImportViewController(presenter: fixture.presenter)
        fixture.presenter.view = controller
        controller.loadViewIfNeeded()
        fixture.presenter.didReceiveAccountImport(metadata: metadata)
        fixture.fill(source: "{\"fixture\":true}")
        controller.rootView.usernameTextField.text = "Restored wallet"
        controller.rootView.passwordTextField.text = "fixture password"
        XCTAssertTrue(controller.rootView.usernameTextField.isUserInteractionEnabled)
        XCTAssertTrue(controller.rootView.passwordTextField.isUserInteractionEnabled)
        fixture.presenter.applyLocalization()
        controller.applyLocalization()
        XCTAssertEqual(controller.rootView.usernameTextField.text, "Restored wallet")
        XCTAssertEqual(controller.rootView.passwordTextField.text, "fixture password")
        XCTAssertTrue(controller.rootView.usernameTextField.isUserInteractionEnabled)
        XCTAssertTrue(controller.rootView.passwordTextField.isUserInteractionEnabled)
    }

    @MainActor
    func testViewLocalizationRefreshesSourceLabelWithoutResettingFields() throws {
        let fixture = AccountImportContractFixture(source: .keystore)
        let metadata = try XCTUnwrap(fixture.presenter.metadata)
        let controller = AccountImportViewController(presenter: fixture.presenter)
        let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        controller.localizationManager = localization
        fixture.presenter.view = controller
        controller.loadViewIfNeeded()
        fixture.presenter.didReceiveAccountImport(metadata: metadata)
        controller.rootView.passwordTextField.text = "fixture password"
        localization.selectedLocalization = "fr"
        XCTAssertEqual(
            controller.rootView.sourceTypeView.actionControl.contentView.subtitleLabelView.text,
            AccountImportSource.keystore.titleForLocale(Locale(identifier: "fr"))
        )
        XCTAssertEqual(controller.rootView.passwordTextField.text, "fixture password")
        XCTAssertTrue(controller.rootView.passwordTextField.isUserInteractionEnabled)
    }
}
