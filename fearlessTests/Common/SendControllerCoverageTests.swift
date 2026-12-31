import UIKit
import XCTest
@testable import fearless

final class SendControllerCoverageTests: XCTestCase {
    func testLoadConfiguresTextDelegatesAndCallsPresenterOnce() throws {
        let fixture = try SendControllerFixture()
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.output.actions, ["load"])
        XCTAssertTrue(fixture.view.rootView.amountView.textField.delegate === fixture.view)
        XCTAssertTrue(fixture.view.rootView.searchView.textField.delegate === fixture.view)
    }

    func testNavigationAndSelectionActionsReachOutputInOrder() throws {
        let fixture = try SendControllerFixture()
        let root = fixture.view.rootView
        root.navigationBar.backButton.sendActions(for: .touchUpInside)
        root.scanButton.sendActions(for: .touchUpInside)
        root.historyButton.sendActions(for: .touchUpInside)
        root.amountView.selectHandler?()
        root.searchView.onPasteTapped?()
        XCTAssertEqual(fixture.output.actions, ["load", "back", "scan", "history", "asset", "paste"])
    }

    func testContinueAccessibilityActionRequiresUsableInputs() throws {
        let fixture = try SendControllerFixture()
        fixture.view.didStopFeeCalculation()
        XCTAssertFalse(fixture.view.rootView.actionButton.accessibilityActivate())
        fixture.bindValidTransfer()
        XCTAssertTrue(fixture.view.rootView.actionButton.accessibilityActivate())
        XCTAssertEqual(fixture.output.actions, ["load", "continue"])
    }

    func testFeeLoadingBlocksActivationUntilCalculationEnds() throws {
        let fixture = try SendControllerFixture()
        fixture.bindValidTransfer()
        fixture.view.didStartFeeCalculation()
        XCTAssertTrue(fixture.view.rootView.actionButton.activityIndicator.isAnimating)
        XCTAssertFalse(fixture.view.rootView.actionButton.accessibilityActivate())
        fixture.view.didStopFeeCalculation()
        XCTAssertFalse(fixture.view.rootView.actionButton.activityIndicator.isAnimating)
        XCTAssertTrue(fixture.view.rootView.actionButton.accessibilityActivate())
    }

    func testGeneralLoadingUsesTheSameInteractionBoundary() throws {
        let fixture = try SendControllerFixture()
        fixture.bindValidTransfer()
        fixture.view.didStartLoading()
        XCTAssertFalse(fixture.view.rootView.actionButton.accessibilityActivate())
        fixture.view.didStopLoading()
        XCTAssertTrue(fixture.view.rootView.actionButton.accessibilityActivate())
    }

    func testSendAllSwitchReportsUserChangesWithoutEchoingProgrammaticState() throws {
        let fixture = try SendControllerFixture()
        fixture.view.switchEnableSendAllState(enabled: true)
        XCTAssertTrue(fixture.output.sendAllStates.isEmpty)
        fixture.view.rootView.sendAllSwitch.sendActions(for: .valueChanged)
        fixture.view.switchEnableSendAllState(enabled: false)
        fixture.view.rootView.sendAllSwitch.sendActions(for: .valueChanged)
        XCTAssertEqual(fixture.output.sendAllStates, [true, false])
    }

    func testHistoryVisibilityCanBeRestored() throws {
        let fixture = try SendControllerFixture()
        fixture.view.setHistoryButton(isVisible: false)
        XCTAssertTrue(fixture.view.rootView.historyButton.isHidden)
        fixture.view.setHistoryButton(isVisible: true)
        XCTAssertFalse(fixture.view.rootView.historyButton.isHidden)
    }

    func testInputAccessoryCanBeInstalledAndRemoved() throws {
        let fixture = try SendControllerFixture()
        fixture.view.setInputAccessoryView(visible: true)
        XCTAssertNotNil(fixture.view.rootView.amountView.textField.inputAccessoryView)
        fixture.view.setInputAccessoryView(visible: false)
        XCTAssertNil(fixture.view.rootView.amountView.textField.inputAccessoryView)
    }

    func testLockedTransferDisablesRecipientAssetAndAmountEditing() throws {
        let fixture = try SendControllerFixture()
        fixture.view.didBlockUserInteractive(isUserInteractiveAmount: false)
        let root = fixture.view.rootView
        XCTAssertFalse(root.searchView.isUserInteractionEnabled)
        XCTAssertFalse(root.selectNetworkView.isUserInteractionEnabled)
        XCTAssertFalse(root.amountView.textField.isUserInteractionEnabled)
        XCTAssertNil(root.amountView.selectHandler)
        XCTAssertTrue(root.optionsStackView.isHidden)
    }

    func testEditableAmountTransferKeepsOnlyItsAmountInputEnabled() throws {
        let fixture = try SendControllerFixture()
        fixture.view.didBlockUserInteractive(isUserInteractiveAmount: true)
        XCTAssertTrue(fixture.view.rootView.amountView.textField.isUserInteractionEnabled)
        XCTAssertFalse(fixture.view.rootView.searchView.isUserInteractionEnabled)
    }

    func testRecipientPasteRoutesCompleteAddressWithoutManualCharacterInsertion() throws {
        let fixture = try SendControllerFixture()
        let field = fixture.view.rootView.searchView.textField
        XCTAssertFalse(fixture.view.textField(
            field,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "address"
        ))
        XCTAssertEqual(fixture.output.addresses, ["address"])
        XCTAssertFalse(fixture.view.textField(
            field,
            shouldChangeCharactersIn: NSRange(location: 3, length: 0),
            replacementString: "a"
        ))
        XCTAssertEqual(fixture.output.addresses.count, 1)
    }

    func testRecipientClearAndReturnUseTheCorrectField() throws {
        let fixture = try SendControllerFixture()
        let root = fixture.view.rootView
        XCTAssertTrue(fixture.view.textFieldShouldClear(root.amountView.textField))
        XCTAssertTrue(fixture.output.addresses.isEmpty)
        XCTAssertTrue(fixture.view.textFieldShouldClear(root.searchView.textField))
        root.searchView.textField.text = "new-recipient"
        XCTAssertFalse(fixture.view.textFieldShouldReturn(root.searchView.textField))
        XCTAssertEqual(fixture.output.addresses, ["", "new-recipient"])
    }

    func testAmountEditingUsesItsCurrentModelAndDebouncesToLatestValue() throws {
        let fixture = try SendControllerFixture()
        let window = try fixture.present()
        defer { window.isHidden = true }
        let model = fixture.input(1)
        fixture.view.didReceive(amountInputViewModel: model)
        model.didUpdateAmount(to: 2)
        model.didUpdateAmount(to: 3)
        drainDebounce()
        XCTAssertEqual(fixture.view.rootView.amountView.textField.text, "3")
        XCTAssertEqual(fixture.output.amounts, [3])
    }

    func testReplacingInputDetachesThePreviousObservable() throws {
        let fixture = try SendControllerFixture()
        let window = try fixture.present()
        defer { window.isHidden = true }
        let previous = fixture.input(1)
        fixture.view.didReceive(amountInputViewModel: previous)
        fixture.view.didReceive(amountInputViewModel: fixture.input(2))
        previous.didUpdateAmount(to: 9)
        drainDebounce()
        XCTAssertTrue(fixture.output.amounts.isEmpty)
        XCTAssertEqual(fixture.view.rootView.amountView.textField.text, "2")
    }

    func testClearingInputRemovesItsDisplayedAmountAndObserver() throws {
        let fixture = try SendControllerFixture()
        let window = try fixture.present()
        defer { window.isHidden = true }
        let model = fixture.input(1)
        fixture.view.didReceive(amountInputViewModel: model)
        fixture.view.didReceive(amountInputViewModel: nil)
        XCTAssertTrue(fixture.view.rootView.amountView.textField.text?.isEmpty != false)
        model.didUpdateAmount(to: 9)
        drainDebounce()
        XCTAssertTrue(fixture.output.amounts.isEmpty)
    }

    func testReplacingInputCancelsAnAlreadyScheduledOldAmountCallback() throws {
        let fixture = try SendControllerFixture()
        let model = fixture.input(1)
        fixture.view.didReceive(amountInputViewModel: model)
        model.didUpdateAmount(to: 3)
        fixture.view.didReceive(amountInputViewModel: fixture.input(2))
        drainDebounce()
        XCTAssertTrue(fixture.output.amounts.isEmpty)
    }

    func testClearedAmountImmediatelyDisablesAFormerlyValidContinueButton() throws {
        let fixture = try SendControllerFixture()
        fixture.bindValidTransfer()
        XCTAssertTrue(fixture.view.rootView.actionButton.isEnabled)
        fixture.view.didReceive(amountInputViewModel: nil)
        XCTAssertFalse(fixture.view.rootView.actionButton.isEnabled)
    }

    func testClearedRecipientImmediatelyDisablesAFormerlyValidContinueButton() throws {
        let fixture = try SendControllerFixture()
        fixture.bindValidTransfer()
        fixture.view.didReceive(viewModel: RecipientViewModel(
            address: "",
            icon: nil,
            isValid: false,
            canEditing: true
        ))
        XCTAssertFalse(fixture.view.rootView.actionButton.isEnabled)
    }

    func testLocalizationRefreshesAnAlreadyLoadedScreen() throws {
        let fixture = try SendControllerFixture()
        fixture.locale.selectedLocalization = "ja"
        fixture.view.applyLocalization()
        XCTAssertEqual(fixture.view.rootView.locale.identifier, "ja")
        XCTAssertEqual(
            fixture.view.rootView.navigationTitleLabel.text,
            R.string.localizable.sendFundTitle(preferredLanguages: ["ja"])
        )
    }

    func testReceivingTheSameInputTwiceDoesNotDuplicateChanges() throws {
        let fixture = try SendControllerFixture()
        let window = try fixture.present()
        defer { window.isHidden = true }
        let model = fixture.input(1)
        fixture.view.didReceive(amountInputViewModel: model)
        fixture.view.didReceive(amountInputViewModel: model)
        model.didUpdateAmount(to: 2)
        drainDebounce()
        XCTAssertEqual(fixture.output.amounts, [2])
    }

    private func drainDebounce() {
        let completed = expectation(description: "Amount debounce completes")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { completed.fulfill() }
        wait(for: [completed], timeout: 2)
    }
}
