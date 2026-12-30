@testable import fearless
import SoraFoundation
import UIKit
import XCTest

final class StakingSetupInputScreenTests: XCTestCase {
    func testInitialNibLoadsPresenterOnceAndDisablesContinue() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.loadViewIfNeeded()
        XCTAssertEqual(fixture.presenter.actions, ["setup"])
        XCTAssertFalse(fixture.action.isEnabled)
        XCTAssertNotNil(fixture.input.textField.delegate)
        XCTAssertNotNil(fixture.input.textField.inputAccessoryView)
        XCTAssertEqual(fixture.input.textField.keyboardType, .decimalPad)
    }

    func testContinueRequiresBothValidAmountAndReadyState() throws {
        let fixture = try StakingSetupScreenFixture()
        for value: Decimal in [-1, 0, 2.25] {
            for ready in [false, true] {
                fixture.controller.didReceive(viewModel: fixture.state(amount: fixture.amount(value), available: ready))
                XCTAssertEqual(fixture.action.isEnabled, value > 0 && ready)
            }
        }
    }

    func testInputModelNotificationRefreshesTextAndAmount() throws {
        let fixture = try StakingSetupScreenFixture()
        let model = fixture.amount(1)
        fixture.controller.didReceive(viewModel: fixture.state(amount: model))
        model.didUpdateAmount(to: 2.25)
        XCTAssertEqual(fixture.input.fieldText, "2.25")
        XCTAssertEqual(fixture.presenter.amounts, [2.25])
    }

    func testInputReplacementDetachesPreviousObserver() throws {
        let fixture = try StakingSetupScreenFixture()
        let previous = fixture.amount(1)
        let current = fixture.amount(2)
        fixture.controller.didReceiveInput(viewModel: LocalizableResource { _ in previous })
        fixture.controller.didReceiveInput(viewModel: LocalizableResource { _ in current })
        previous.didUpdateAmount(to: 99)
        XCTAssertEqual(fixture.input.fieldText, "2")
        XCTAssertTrue(fixture.presenter.amounts.isEmpty)
        current.didUpdateAmount(to: 3)
        XCTAssertEqual(fixture.presenter.amounts, [3])
    }

    func testTextEditUsesInputModelAndDoesNotDuplicateUIKitReplacement() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceive(viewModel: fixture.state(amount: fixture.amount(1)))
        let field = try XCTUnwrap(fixture.input.textField)
        XCTAssertFalse(fixture.controller.textField(
            field,
            shouldChangeCharactersIn: NSRange(location: 0, length: 1),
            replacementString: "2.25"
        ))
        XCTAssertEqual(field.text, "2.25")
        XCTAssertEqual(fixture.presenter.amounts, [2.25])
    }

    func testUnboundInputRejectsEdit() throws {
        let fixture = try StakingSetupScreenFixture()
        XCTAssertFalse(fixture.controller.textField(
            fixture.input.textField,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "1"
        ))
        XCTAssertTrue(fixture.presenter.amounts.isEmpty)
    }

    func testPercentageSelectionKeepsFractionalValues() throws {
        let fixture = try StakingSetupScreenFixture()
        for value: Float in [0.25, 0.5, 0.75, 1] {
            fixture.controller.didSelect(on: AmountInputAccessoryView(), percentage: value)
        }
        fixture.controller.didSelectDone(on: AmountInputAccessoryView())
        XCTAssertEqual(fixture.presenter.percentages, [0.25, 0.5, 0.75, 1])
    }

    func testContinueControlForwardsOnce() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceive(viewModel: fixture.state(amount: fixture.amount(2)))
        fixture.action.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.actions, ["setup", "proceed"])
    }

    func testPartialStateWithoutInputPreservesBoundAmount() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceive(viewModel: fixture.state(amount: fixture.amount(2)))
        fixture.controller.didReceive(viewModel: fixture.state(amount: nil))
        XCTAssertTrue(fixture.action.isEnabled)
        XCTAssertEqual(fixture.input.fieldText, "2")
    }

    func testPartialStateWithoutInputKeepsBoundObserver() throws {
        let fixture = try StakingSetupScreenFixture()
        let previous = fixture.amount(2)
        fixture.controller.didReceive(viewModel: fixture.state(amount: previous))
        fixture.controller.didReceive(viewModel: fixture.state(amount: nil))
        previous.didUpdateAmount(to: 99)
        XCTAssertEqual(fixture.presenter.amounts, [99])
    }

    func testFeeRebindAndLocaleUseCurrentValues() throws {
        let fixture = try StakingSetupScreenFixture()
        let fee = LocalizableResource<BalanceViewModelProtocol> { locale in
            BalanceViewModel(amount: "fee-\(locale.identifier)", price: "$0.2")
        }
        fixture.controller.didReceiveFee(viewModel: fee)
        fixture.locale.selectedLocalization = "ja"
        fixture.controller.applyLocalization()
        XCTAssertTrue(fixture.labels().contains("fee-ja"))
        XCTAssertFalse(fixture.labels().contains("fee-en"))
        fixture.controller.didReceiveFee(viewModel: nil)
        XCTAssertFalse(fixture.labels().contains("fee-ja"))
    }

    func testStateWithoutFeeClearsPreviousFee() throws {
        let fixture = try StakingSetupScreenFixture()
        let fee = LocalizableResource<BalanceViewModelProtocol> { _ in
            BalanceViewModel(amount: "old-fee", price: "$0.2")
        }
        fixture.controller.didReceive(viewModel: fixture.state(amount: fixture.amount(2), fee: fee))
        fixture.controller.didReceive(viewModel: fixture.state(amount: fixture.amount(2)))
        XCTAssertFalse(fixture.labels().contains("old-fee"))
    }
}
