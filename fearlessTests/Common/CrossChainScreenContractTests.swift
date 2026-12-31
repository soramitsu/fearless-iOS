import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class CrossChainScreenContractTests: XCTestCase {
    func testLoadNotifiesOutputAndStartsWithoutEnabledPreview() throws {
        let fixture = try CrossChainScreenFixture()
        XCTAssertEqual(fixture.output.loads, 1)
        XCTAssertFalse(fixture.view.rootView.actionButton.isEnabled)
    }

    func testActionBindingsUseCurrentScreenOutput() throws {
        let fixture = try CrossChainScreenFixture(); fixture.ready()
        fixture.view.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        fixture.view.rootView.actionButton.sendActions(for: .touchUpInside)
        fixture.view.rootView.scanButton.sendActions(for: .touchUpInside)
        fixture.view.rootView.historyButton.sendActions(for: .touchUpInside)
        fixture.view.rootView.myWalletsButton.sendActions(for: .touchUpInside)
        fixture.view.rootView.searchView.onPasteTapped?()
        fixture.view.rootView.amountView.selectHandler?()
        fixture.view.rootView.destSelectNetworkView.sendActions(for: .touchUpInside)
        XCTAssertEqual(
            fixture.output.actions,
            ["back", "continue", "scan", "history", "wallet", "paste", "asset", "network"]
        )
    }

    func testPreviewRequiresValidNonemptyRecipient() throws {
        let fixture = try CrossChainScreenFixture(); fixture.ready()
        for (address, valid) in [("recipient", false), ("", true)] {
            fixture.view.didReceive(recipientViewModel: RecipientViewModel(
                address: address,
                icon: nil,
                isValid: valid,
                canEditing: true
            ))
            XCTAssertFalse(fixture.view.rootView.actionButton.isEnabled)
        }
    }

    func testLoadingBlocksAccessibilityActivationUntilSettled() throws {
        let fixture = try CrossChainScreenFixture(); fixture.ready()
        fixture.view.setButtonLoadingState(isLoading: true)
        XCTAssertFalse(fixture.view.rootView.actionButton.accessibilityActivate())
        XCTAssertTrue(fixture.output.actions.isEmpty)
        fixture.view.setButtonLoadingState(isLoading: false)
        XCTAssertTrue(fixture.view.rootView.actionButton.accessibilityActivate())
        XCTAssertEqual(fixture.output.actions, ["continue"])
    }

    func testClearingAmountModelClearsVisibleText() throws {
        let fixture = try CrossChainScreenFixture(); fixture.ready()
        fixture.view.didReceive(amountInputViewModel: nil)
        XCTAssertTrue(fixture.view.rootView.amountView.textField.text.or("").isEmpty)
        XCTAssertFalse(fixture.view.rootView.actionButton.isEnabled)
    }

    func testInvalidAmountDisablesPreviewBeforeDebouncedCallback() throws {
        let fixture = try CrossChainScreenFixture(); fixture.ready()
        let amount = fixture.amount(3); fixture.view.didReceive(amountInputViewModel: amount)
        amount.didUpdateAmount(to: 0)
        XCTAssertFalse(fixture.view.rootView.actionButton.isEnabled)
        NSObject.cancelPreviousPerformRequests(withTarget: fixture.view)
    }

    func testReplacingInputDetachesOldModelCallbacks() throws {
        let fixture = try CrossChainScreenFixture()
        let old = fixture.amount(1); let current = fixture.amount(2)
        fixture.view.didReceive(amountInputViewModel: old); fixture.view
            .didReceive(amountInputViewModel: current)
        let noCallback = expectation(description: "obsolete input must not emit current amount"); noCallback
            .isInverted = true
        fixture.output.amountHandler = { _ in noCallback.fulfill() }
        old.didUpdateAmount(to: 9)
        wait(for: [noCallback], timeout: 0.8)
        XCTAssertTrue(fixture.output.amounts.isEmpty)
    }

    func testCurrentInputEmitsItsDebouncedAmount() throws {
        let fixture = try CrossChainScreenFixture(); let amount = fixture.amount(1)
        fixture.view.didReceive(amountInputViewModel: amount)
        let callback = expectation(description: "current amount delivered")
        fixture.output.amountHandler = { value in XCTAssertEqual(value, 3); callback.fulfill() }
        amount.didUpdateAmount(to: 3); wait(for: [callback], timeout: 2)
        XCTAssertEqual(fixture.output.amounts, [3])
    }

    func testFeeRebindingShowsAndClearsBothRows() throws {
        let fixture = try CrossChainScreenFixture()
        let fee = LocalizableResource<BalanceViewModelProtocol> { _ in
            BalanceViewModel(amount: "1 DOT", price: "$2")
        }
        fixture.view.didReceive(originFeeViewModel: fee); fixture.view
            .didReceive(destinationFeeViewModel: fee)
        XCTAssertFalse(fixture.view.rootView.originNetworkFeeView.isHidden)
        XCTAssertFalse(fixture.view.rootView.destinationNetworkFeeView.isHidden)
        fixture.view.didReceive(originFeeViewModel: nil); fixture.view
            .didReceive(destinationFeeViewModel: nil)
        XCTAssertTrue(fixture.view.rootView.originNetworkFeeView.isHidden)
        XCTAssertTrue(fixture.view.rootView.destinationNetworkFeeView.isHidden)
    }

    func testPercentageAccessoryDelegatesFraction() throws {
        let fixture = try CrossChainScreenFixture()
        fixture.view.didSelect(on: AmountInputAccessoryView(), percentage: 0.5)
        XCTAssertEqual(fixture.output.percentages, [0.5])
    }
}
