import SoraFoundation
import SoraUI
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class NetworkInfoScreenContractTests: XCTestCase {
    func testNativeNibLoadsPresenterOnceWithoutRequestingChanges() throws {
        let f = try NetworkInfoScreenFixture()
        f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.setups, 1)
        XCTAssertEqual(f.output.updates, 0)
        XCTAssertEqual(f.output.copies, 0)
        XCTAssertEqual(f.output.closes, 0)
    }

    func testInitialValuesRemainSeparateAndUpdateStartsDisabled() throws {
        let f = try NetworkInfoScreenFixture()
        XCTAssertEqual(try f.name().text, "Synthetic node")
        XCTAssertEqual(try f.node().text, "wss://synthetic.invalid")
        XCTAssertFalse(try f.update().isEnabled)
    }

    func testNativeFieldsUseNameAndUrlKeyboardSemantics() throws {
        let f = try NetworkInfoScreenFixture()
        XCTAssertEqual(try f.name().textField.textContentType, .nickname)
        XCTAssertEqual(try f.name().textField.returnKeyType, .done)
        XCTAssertEqual(try f.node().textField.textContentType, .URL)
        XCTAssertEqual(try f.node().textField.keyboardType, .URL)
        XCTAssertEqual(try f.node().textField.autocapitalizationType, .none)
        XCTAssertEqual(try f.node().textField.spellCheckingType, .no)
        XCTAssertTrue(try f.name().delegate === f.screen)
        XCTAssertTrue(try f.node().delegate === f.screen)
    }

    func testUnboundScreenHasNoUpdateAction() throws {
        let f = try NetworkInfoScreenFixture(bind: false)
        XCTAssertTrue(f.controls("actionUpdate").isEmpty)
    }

    func testReadOnlyModelsDisableFieldsAndRemoveUpdateAction() throws {
        let f = try NetworkInfoScreenFixture(nameEnabled: false, nodeEnabled: false)
        XCTAssertFalse(try f.name().isUserInteractionEnabled)
        XCTAssertFalse(try f.node().isUserInteractionEnabled)
        XCTAssertTrue(f.controls("actionUpdate").isEmpty)
    }

    func testEditableNameWithReadOnlyAddressCanEnableUpdate() throws {
        let f = try NetworkInfoScreenFixture(nodeEnabled: false)
        XCTAssertTrue(try f.name().isUserInteractionEnabled)
        XCTAssertFalse(try f.node().isUserInteractionEnabled)
        XCTAssertTrue(try f.replace(f.name(), with: "Renamed node"))
        XCTAssertTrue(try f.update().isEnabled)
        XCTAssertEqual(f.nodeHandler.value, "wss://synthetic.invalid")
    }

    func testEditableAddressWithReadOnlyNameCanEnableUpdate() throws {
        let f = try NetworkInfoScreenFixture(nameEnabled: false)
        XCTAssertFalse(try f.name().isUserInteractionEnabled)
        XCTAssertTrue(try f.node().isUserInteractionEnabled)
        XCTAssertTrue(try f.replace(f.node(), with: "wss://replacement.invalid"))
        XCTAssertTrue(try f.update().isEnabled)
        XCTAssertEqual(f.nameHandler.value, "Synthetic node")
    }

    func testEditingNameUpdatesOnlyNameModel() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.name(), with: "Edited name")
        XCTAssertEqual(f.nameHandler.value, "Edited name")
        XCTAssertEqual(f.nodeHandler.value, "wss://synthetic.invalid")
        XCTAssertTrue(try f.update().isEnabled)
        XCTAssertEqual(f.output.updates, 0)
    }

    func testEditingAddressUpdatesOnlyAddressModel() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.node(), with: "wss://new.invalid")
        XCTAssertEqual(f.nodeHandler.value, "wss://new.invalid")
        XCTAssertEqual(f.nameHandler.value, "Synthetic node")
        XCTAssertTrue(try f.update().isEnabled)
    }

    func testEmptyNameDisablesUpdateUntilRestored() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.name(), with: "")
        XCTAssertFalse(try f.update().isEnabled)
        try f.replace(f.name(), with: "Restored name")
        XCTAssertTrue(try f.update().isEnabled)
    }

    func testEmptyAddressDisablesUpdateUntilRestored() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.node(), with: "")
        XCTAssertFalse(try f.update().isEnabled)
        try f.replace(f.node(), with: "wss://restored.invalid")
        XCTAssertTrue(try f.update().isEnabled)
    }

    func testNameModelAloneCannotEnableUpdate() throws {
        let f = try NetworkInfoScreenFixture(bind: false)
        f.screen.set(nameViewModel: InputViewModel(inputHandler: f.nameHandler))
        try f.replace(f.name(), with: "Edited name")
        XCTAssertFalse(try f.update().isEnabled)
    }

    func testAddressModelAloneCannotEnableUpdate() throws {
        let f = try NetworkInfoScreenFixture(bind: false)
        f.screen.set(nodeViewModel: InputViewModel(inputHandler: f.nodeHandler))
        try f.replace(f.node(), with: "wss://edited.invalid")
        XCTAssertFalse(try f.update().isEnabled)
    }

    func testRebindingOnlyDirtyNameClearsPendingUpdate() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.name(), with: "Edited name")
        XCTAssertTrue(try f.update().isEnabled)
        f.screen.set(nameViewModel: InputViewModel(inputHandler: f.nameHandler))
        XCTAssertFalse(try f.update().isEnabled)
        XCTAssertEqual(try f.name().text, "Edited name")
    }

    func testRebindingOnlyDirtyAddressClearsPendingUpdate() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.node(), with: "wss://edited.invalid")
        XCTAssertTrue(try f.update().isEnabled)
        f.screen.set(nodeViewModel: InputViewModel(inputHandler: f.nodeHandler))
        XCTAssertFalse(try f.update().isEnabled)
    }

    func testRebindingNamePreservesPendingAddressEdit() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.node(), with: "wss://edited.invalid")
        f.screen.set(nameViewModel: InputViewModel(inputHandler: f.nameHandler))
        XCTAssertTrue(try f.update().isEnabled)
        XCTAssertEqual(try f.node().text, "wss://edited.invalid")
    }

    func testRebindingAddressPreservesPendingNameEdit() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.name(), with: "Edited name")
        f.screen.set(nodeViewModel: InputViewModel(inputHandler: f.nodeHandler))
        XCTAssertTrue(try f.update().isEnabled)
        XCTAssertEqual(try f.name().text, "Edited name")
    }

    func testRepeatedBindingDoesNotDuplicateUpdateButton() throws {
        let f = try NetworkInfoScreenFixture()
        let original = try f.update()
        for _ in 0 ..< 3 {
            f.screen.set(nodeViewModel: InputViewModel(inputHandler: f.nodeHandler))
            f.screen.set(nameViewModel: InputViewModel(inputHandler: f.nameHandler))
        }
        XCTAssertTrue(try f.update() === original)
        XCTAssertFalse(original.isEnabled)
    }

    func testReplacingBothModelsWithReadOnlyValuesRemovesUpdateButton() throws {
        let f = try NetworkInfoScreenFixture()
        let original = try f.update()
        f.screen.set(nameViewModel: InputViewModel(inputHandler: InputHandler(value: "Fixed name", enabled: false)))
        XCTAssertTrue(try f.update() === original)
        f.screen.set(nodeViewModel: InputViewModel(inputHandler: InputHandler(value: "wss://fixed.invalid", enabled: false)))
        XCTAssertTrue(f.controls("actionUpdate").isEmpty)
        XCTAssertNil(original.superview)
        XCTAssertFalse(try f.name().isUserInteractionEnabled)
        XCTAssertFalse(try f.node().isUserInteractionEnabled)
    }

    func testSwitchingReadOnlyNameBackToEditableRestoresOneDisabledButton() throws {
        let f = try NetworkInfoScreenFixture(nameEnabled: false, nodeEnabled: false)
        f.screen.set(nameViewModel: InputViewModel(inputHandler: InputHandler(value: "Editable name")))
        XCTAssertTrue(try f.name().isUserInteractionEnabled)
        XCTAssertFalse(try f.update().isEnabled)
        try f.replace(f.name(), with: "Edited name")
        XCTAssertTrue(try f.update().isEnabled)
    }

    func testRejectedNameReplacementPreservesAcceptedModelAndDisplay() throws {
        let f = try NetworkInfoScreenFixture(digitsOnly: true)
        XCTAssertFalse(try f.replace(f.name(), with: "12x3"))
        XCTAssertEqual(f.nameHandler.value, "123")
        XCTAssertEqual(try f.name().text, "123")
        XCTAssertEqual(f.nodeHandler.value, "456")
    }

    func testRejectedAddressReplacementPreservesAcceptedModelAndDisplay() throws {
        let f = try NetworkInfoScreenFixture(digitsOnly: true)
        XCTAssertFalse(try f.replace(f.node(), with: "45x6"))
        XCTAssertEqual(f.nodeHandler.value, "456")
        XCTAssertEqual(try f.node().text, "456")
        XCTAssertEqual(f.nameHandler.value, "123")
    }

    func testUnexpectedNameEditingEventResynchronizesDisplayFromModel() throws {
        let f = try NetworkInfoScreenFixture()
        let field = try f.name()
        field.text = "keyboard drift"
        field.sendActions(for: .editingChanged)
        XCTAssertEqual(field.text, "Synthetic node")
        XCTAssertEqual(f.nameHandler.value, "Synthetic node")
    }

    func testUnexpectedAddressEditingEventResynchronizesDisplayFromModel() throws {
        let f = try NetworkInfoScreenFixture()
        let field = try f.node()
        field.text = "keyboard drift"
        field.sendActions(for: .editingChanged)
        XCTAssertEqual(field.text, "wss://synthetic.invalid")
        XCTAssertEqual(f.nodeHandler.value, "wss://synthetic.invalid")
    }

    func testNativeCopyButtonForwardsOnlyCopyIntent() throws {
        let f = try NetworkInfoScreenFixture()
        let buttons = f.controls("actionNodeCopy")
        XCTAssertEqual(buttons.count, 1)
        try XCTUnwrap(buttons.first).sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.copies, 1)
        XCTAssertEqual(f.output.updates, 0)
        XCTAssertEqual(f.output.closes, 0)
    }

    func testNativeCloseItemForwardsOnlyCloseIntent() throws {
        let f = try NetworkInfoScreenFixture()
        let item = try XCTUnwrap(f.screen.navigationItem.leftBarButtonItem)
        XCTAssertTrue(item.target === f.screen)
        let action = try XCTUnwrap(item.action)
        XCTAssertTrue(UIApplication.shared.sendAction(action, to: item.target, from: item, for: nil))
        XCTAssertEqual(f.output.closes, 1)
        XCTAssertEqual(f.output.copies, 0)
        XCTAssertEqual(f.output.updates, 0)
    }

    func testEnabledNativeUpdateButtonForwardsOneUpdateIntent() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.name(), with: "Edited name")
        let button = try f.update()
        XCTAssertTrue(button.isEnabled)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.updates, 1)
        XCTAssertEqual(f.output.copies, 0)
        XCTAssertEqual(f.output.closes, 0)
    }

    func testReturnDismissesNameKeyboardWithoutSubmitting() throws {
        let f = try NetworkInfoScreenFixture()
        f.show()
        let field = try f.name()
        XCTAssertTrue(field.textField.becomeFirstResponder())
        XCTAssertFalse(f.screen.animatedTextFieldShouldReturn(field))
        XCTAssertFalse(field.textField.isFirstResponder)
        XCTAssertEqual(f.output.updates, 0)
    }

    func testReturnDismissesAddressKeyboardWithoutSubmitting() throws {
        let f = try NetworkInfoScreenFixture()
        f.show()
        let field = try f.node()
        XCTAssertTrue(field.textField.becomeFirstResponder())
        XCTAssertFalse(f.screen.animatedTextFieldShouldReturn(field))
        XCTAssertFalse(field.textField.isFirstResponder)
        XCTAssertEqual(f.output.updates, 0)
    }

    func testLocalizationBeforeLoadingDoesNotCreateViewOrCallPresenter() throws {
        let f = try NetworkInfoScreenFixture(load: false)
        f.screen.applyLocalization()
        XCTAssertFalse(f.screen.isViewLoaded)
        XCTAssertEqual(f.output.setups, 0)
    }

    func testLocalizationRefreshKeepsEditsAndUpdateAvailability() throws {
        let f = try NetworkInfoScreenFixture()
        try f.replace(f.name(), with: "Edited name")
        f.screen.applyLocalization()
        XCTAssertEqual(f.screen.title, R.string.localizable.networkInfoTitle(preferredLanguages: ["en"]))
        XCTAssertEqual(try f.update().imageWithTitleView?.title, R.string.localizable.commonUpdate(preferredLanguages: ["en"]))
        XCTAssertEqual(try f.name().text, "Edited name")
        XCTAssertTrue(try f.update().isEnabled)
        XCTAssertEqual(f.output.setups, 1)
    }

    func testLocalChainNameAppearsWhenIconIsAbsent() throws {
        let f = try NetworkInfoScreenFixture()
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "synthetic-chain",
            parentId: nil,
            paraId: nil,
            name: "Synthetic network",
            xcm: nil,
            nodes: [],
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        f.screen.set(chain: chain)
        let network = try XCTUnwrap(f.descendants(DetailsTriangularedView.self).first)
        XCTAssertEqual(network.title, R.string.localizable.commonNetwork(preferredLanguages: ["en"]))
        XCTAssertEqual(network.subtitle, "Synthetic network")
        XCTAssertEqual(f.output.updates, 0)
    }
}
