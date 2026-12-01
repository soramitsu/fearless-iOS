import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PoolCreateControllerContractsTests: XCTestCase {
    func testLoadingWiresDelegatesAndPresenterExactlyOnce() throws {
        let fixture = try PoolCreateControllerFixture()
        fixture.controller.loadViewIfNeeded()
        XCTAssertEqual(fixture.output.loads, 1)
        XCTAssertTrue(fixture.layout.amountView.textField.delegate === fixture.controller)
        XCTAssertTrue(fixture.layout.poolNameInputView.animatedInputField.delegate === fixture.controller)
        XCTAssertNotNil(fixture.layout.amountView.textField.inputAccessoryView)
        XCTAssertFalse(fixture.layout.feeView.actionButton.isEnabled)
    }

    func testPublicControlActionsRouteToTheirOwnPresenterMethods() throws {
        let fixture = try PoolCreateControllerFixture()
        fixture.bindName("Pool")
        fixture.controller.didReceiveAmountInputViewModel(fixture.amount(10))
        XCTAssertTrue(fixture.layout.feeView.actionButton.isEnabled)
        fixture.layout.nominatorView.sendActions(for: .touchUpInside)
        fixture.layout.bouncerView.sendActions(for: .touchUpInside)
        fixture.layout.rootAccountView.sendActions(for: .touchUpInside)
        fixture.layout.feeView.actionButton.sendActions(for: .touchUpInside)
        fixture.layout.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.output.actions, ["nominator", "bouncer", "root", "create", "back"])
    }

    func testValidAmountAloneCannotEnableCreationWithAnEmptyName() throws {
        let fixture = try PoolCreateControllerFixture()
        fixture.bindName("")
        fixture.controller.didReceiveAmountInputViewModel(fixture.amount(10))
        XCTAssertFalse(fixture.layout.feeView.actionButton.isEnabled)
    }

    func testReceivingACompletedNameAfterAmountImmediatelyEnablesCreation() throws {
        let fixture = try PoolCreateControllerFixture()
        fixture.controller.didReceiveAmountInputViewModel(fixture.amount(10))
        XCTAssertFalse(fixture.layout.feeView.actionButton.isEnabled)
        fixture.bindName("Pool")
        XCTAssertTrue(fixture.layout.feeView.actionButton.isEnabled)
    }

    func testRebindingAnEmptyNameImmediatelyDisablesCreation() throws {
        let fixture = try PoolCreateControllerFixture()
        fixture.bindName("Pool")
        fixture.controller.didReceiveAmountInputViewModel(fixture.amount(10))
        XCTAssertTrue(fixture.layout.feeView.actionButton.isEnabled)
        fixture.bindName("")
        XCTAssertFalse(fixture.layout.feeView.actionButton.isEnabled)
    }

    func testRealAmountObserverUpdatesDisplayedTextAndReportsOneValue() throws {
        let fixture = try PoolCreateControllerFixture()
        let model = fixture.amount(10)
        fixture.controller.didReceiveAmountInputViewModel(model)
        model.didUpdateAmount(to: 12)
        XCTAssertEqual(fixture.layout.amountView.inputFieldText, model.displayAmount)
        XCTAssertEqual(fixture.output.amounts, [12])
    }

    func testReplacingAmountModelDetachesItsOldObservable() throws {
        let fixture = try PoolCreateControllerFixture()
        let old = fixture.amount(10), current = fixture.amount(20)
        fixture.controller.didReceiveAmountInputViewModel(old)
        fixture.controller.didReceiveAmountInputViewModel(current)
        XCTAssertFalse(old.observable.observers.contains { $0.observer === fixture.controller })
        old.didUpdateAmount(to: 30)
        XCTAssertTrue(fixture.output.amounts.isEmpty)
        XCTAssertEqual(fixture.layout.amountView.inputFieldText, current.displayAmount)
        current.didUpdateAmount(to: 25)
        XCTAssertEqual(fixture.output.amounts, [25])
    }

    func testRebindingTheSameAmountModelKeepsOneObserverAndOneCallback() throws {
        let fixture = try PoolCreateControllerFixture()
        let model = fixture.amount(10)
        fixture.controller.didReceiveAmountInputViewModel(model)
        fixture.controller.didReceiveAmountInputViewModel(model)
        XCTAssertEqual(model.observable.observers.filter { $0.observer === fixture.controller }.count, 1)
        model.didUpdateAmount(to: 11)
        XCTAssertEqual(fixture.output.amounts, [11])
    }

    func testAmountDelegateUsesTheRealFormatterAndUpdatesProcessedText() throws {
        let fixture = try PoolCreateControllerFixture()
        let model = fixture.amount(1)
        fixture.controller.didReceiveAmountInputViewModel(model)
        let accepted = fixture.controller.textField(
            fixture.layout.amountView.textField, shouldChangeCharactersIn: NSRange(
                location: 0,
                length: model.displayAmount.utf16.count
            ),
            replacementString: "25"
        )
        XCTAssertFalse(accepted)
        XCTAssertEqual(model.decimalAmount, 25)
        XCTAssertEqual(fixture.layout.amountView.inputFieldText, model.displayAmount)
        XCTAssertEqual(fixture.output.amounts, [25])
    }

    func testAmountEditingBeforeItsModelArrivesDoesNotReportOrEnableCreation() throws {
        let fixture = try PoolCreateControllerFixture()
        fixture.bindName("Pool")
        XCTAssertFalse(fixture.controller.textField(
            fixture.layout.amountView.textField, shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "8"
        ))
        XCTAssertTrue(fixture.output.amounts.isEmpty)
        XCTAssertFalse(fixture.layout.feeView.actionButton.isEnabled)
    }

    func testPoolNameEditingUpdatesTheRealHandlerAndRechecksActionGating() throws {
        let fixture = try PoolCreateControllerFixture()
        let model = fixture.bindName("")
        fixture.controller.didReceiveAmountInputViewModel(fixture.amount(10))
        let accepted = fixture.controller.animatedTextField(
            fixture.layout.poolNameInputView.animatedInputField,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0), replacementString: "Pool"
        )
        XCTAssertTrue(accepted)
        XCTAssertEqual(model.inputHandler.value, "Pool")
        XCTAssertEqual(fixture.output.namesChanged, 1)
        XCTAssertTrue(fixture.layout.feeView.actionButton.isEnabled)
    }

    func testAmountAccessoryPercentageForwardsExactlyTheSelectedFraction() throws {
        let fixture = try PoolCreateControllerFixture()
        let accessory = try XCTUnwrap(
            fixture.layout.amountView.textField
                .inputAccessoryView as? AmountInputAccessoryView
        )
        fixture.controller.didSelect(on: accessory, percentage: 0.5)
        fixture.controller.didSelectDone(on: accessory)
        XCTAssertEqual(fixture.output.percentages, [0.5])
        XCTAssertTrue(fixture.output.amounts.isEmpty)
    }

    func testKeyboardObserverIsInstalledOnlyWhileTheScreenIsVisible() throws {
        let fixture = try PoolCreateControllerFixture()
        fixture.controller.viewWillAppear(false)
        let first = try XCTUnwrap(fixture.controller.keyboardHandler)
        fixture.controller.viewWillAppear(false)
        XCTAssertTrue(fixture.controller.keyboardHandler === first)
        fixture.controller.viewDidDisappear(false)
        XCTAssertNil(fixture.controller.keyboardHandler)
    }
}
