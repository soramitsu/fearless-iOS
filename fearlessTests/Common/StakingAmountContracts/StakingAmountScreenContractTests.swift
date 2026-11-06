import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class StakingAmountScreenContractTests: XCTestCase {
    func testNativeNibLoadsAndSetsUpPresenterExactlyOnce() throws {
        let f = try StakingAmountScreenFixture(); f.screen.loadViewIfNeeded()
        XCTAssertEqual(f.output.events, ["setup"])
        XCTAssertFalse(try f.button().isEnabled)
    }

    func testNativeInputUsesDecimalKeyboardAndCurrentScreenDelegate() throws {
        let f = try StakingAmountScreenFixture(); let input = try f.input()
        XCTAssertEqual(input.textField.keyboardType, .decimalPad)
        XCTAssertTrue(input.textField.delegate === f.screen)
    }

    func testValidAmountAndReadyModelEnableContinue() throws {
        let f = try StakingAmountScreenFixture(); f.amount(17); f.bind()
        XCTAssertTrue(try f.button().isEnabled)
    }

    func testValidAmountStillWaitsForNetworkReadiness() throws {
        let f = try StakingAmountScreenFixture(); f.amount(17); f.bind(ready: false)
        XCTAssertFalse(try f.button().isEnabled)
    }

    func testZeroAmountCannotEnableContinue() throws {
        let f = try StakingAmountScreenFixture(); f.amount(0); f.bind()
        XCTAssertFalse(try f.button().isEnabled)
    }

    func testReadinessLossDisablesAPreviouslyEnabledContinue() throws {
        let f = try StakingAmountScreenFixture(); f.amount(17); f.bind(); f.bind(ready: false)
        XCTAssertFalse(try f.button().isEnabled)
    }

    func testNativeContinueActionReachesPresenterOnce() throws {
        let f = try StakingAmountScreenFixture(); f.amount(17); f.bind()
        XCTAssertTrue(try f.button().accessibilityActivate())
        XCTAssertEqual(f.output.events, ["setup", "proceed"])
    }

    func testLoadingPreventsNativeContinueActivation() throws {
        let f = try StakingAmountScreenFixture(); f.amount(17); f.bind(); f.screen.didStartLoading()
        XCTAssertFalse(try f.button().accessibilityActivate())
        XCTAssertTrue(try f.button().activityIndicator.isAnimating)
        XCTAssertEqual(f.output.events, ["setup"])
    }

    func testLoadingCompletionRestoresReadyContinue() throws {
        let f = try StakingAmountScreenFixture(); f.amount(17); f.bind(); f.screen.didStartLoading(); f.screen.didStopLoading()
        XCTAssertFalse(try f.button().activityIndicator.isAnimating)
        XCTAssertTrue(try f.button().accessibilityActivate())
        XCTAssertEqual(f.output.events.last, "proceed")
    }

    func testLoadingCompletionDoesNotInventReadiness() throws {
        let f = try StakingAmountScreenFixture(); f.amount(17); f.bind(ready: false)
        f.screen.didStartLoading(); f.screen.didStopLoading()
        XCTAssertFalse(try f.button().accessibilityActivate())
    }

    func testInputBindingDisplaysTheRealAmountWithoutSendingAnEdit() throws {
        let f = try StakingAmountScreenFixture(); let model = f.amount(17)
        XCTAssertEqual(try f.input().textField.text, model.displayAmount)
        XCTAssertTrue(f.output.amounts.isEmpty)
    }

    func testEditingNativeInputUpdatesPresenterThroughRealModel() throws {
        let f = try StakingAmountScreenFixture(); let model = f.amount(17); let input = try f.input()
        let result = f.screen.textField(
            input.textField,
            shouldChangeCharactersIn: NSRange(location: 0, length: (model.displayAmount as NSString).length),
            replacementString: "25"
        )
        XCTAssertFalse(result)
        XCTAssertEqual(f.output.amounts, [25])
        XCTAssertEqual(input.textField.text, model.displayAmount)
    }

    func testReplacingInputDetachesThePreviousObserver() throws {
        let f = try StakingAmountScreenFixture(); let previous = f.amount(17); let current = f.amount(23)
        previous.didUpdateAmount(to: 50)
        XCTAssertTrue(f.output.amounts.isEmpty)
        XCTAssertEqual(try f.input().textField.text, current.displayAmount)
        current.didUpdateAmount(to: 30)
        XCTAssertEqual(f.output.amounts, [30])
    }

    func testZeroEditRevokesContinueImmediately() throws {
        let f = try StakingAmountScreenFixture(); let model = f.amount(17); f.bind()
        model.didUpdateAmount(to: 0)
        XCTAssertFalse(try f.button().isEnabled)
        XCTAssertEqual(f.output.amounts, [0])
    }

    func testNativePercentageToolbarRoutesExactFractions() throws {
        let f = try StakingAmountScreenFixture()
        let toolbar = try XCTUnwrap(try f.input().textField.inputAccessoryView as? AmountInputAccessoryView)
        toolbar.actionSelect25(); toolbar.actionSelect50(); toolbar.actionSelect75(); toolbar.actionSelect100()
        XCTAssertEqual(f.output.percentages, [0.25, 0.5, 0.75, 1])
    }

    func testDoneToolbarActionDoesNotChangeAmountOrPercentage() throws {
        let f = try StakingAmountScreenFixture(); f.amount(17)
        let toolbar = try XCTUnwrap(try f.input().textField.inputAccessoryView as? AmountInputAccessoryView)
        toolbar.actionSelectDone()
        XCTAssertTrue(f.output.amounts.isEmpty); XCTAssertTrue(f.output.percentages.isEmpty)
    }

    func testRestakeBindingSelectsOnlyRestakeAndShowsReturns() throws {
        let f = try StakingAmountScreenFixture(); f.bind(reward: f.reward())
        XCTAssertTrue(try f.restake().isSelected); XCTAssertFalse(try f.payout().isSelected)
        XCTAssertEqual(try f.restake().amountTitle, "12 UNIT")
        XCTAssertEqual(try f.payout().incomeTitle, "10%")
    }

    func testUnknownReturnsClearPreviouslyDisplayedAmounts() throws {
        let f = try StakingAmountScreenFixture(); f.bind(reward: f.reward()); f.bind(reward: f.reward(known: false))
        XCTAssertNil(try f.restake().amountTitle); XCTAssertNil(try f.payout().amountTitle)
        XCTAssertNil(try f.restake().priceTitle); XCTAssertNil(try f.payout().incomeTitle)
    }

    func testUnsupportedRestakeIsHidden() throws {
        let f = try StakingAmountScreenFixture(); f.bind(reward: f.reward(payout: true, restakeAvailable: false))
        XCTAssertTrue(try f.restake().isHidden)
        XCTAssertFalse(try f.payout().isHidden)
    }

    func testPayoutBindingCreatesOneAccountSelector() throws {
        let f = try StakingAmountScreenFixture(); f.bind(reward: f.reward(payout: true)); f.bind(reward: f.reward(payout: true))
        let accounts = f.descendants(DetailsTriangularedView.self).filter { $0.subtitle == "Bob" }
        XCTAssertEqual(accounts.count, 1)
        accounts.first?.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.events, ["setup", "account"])
    }

    func testSwitchingBackToRestakeRemovesPayoutAccountSelector() throws {
        let f = try StakingAmountScreenFixture(); f.bind(reward: f.reward(payout: true)); f.bind(reward: f.reward())
        XCTAssertTrue(f.descendants(DetailsTriangularedView.self).filter { $0.subtitle == "Bob" }.isEmpty)
    }

    func testRemovingRewardChoicesRemovesPayoutAccountSelector() throws {
        let f = try StakingAmountScreenFixture(); f.bind(reward: f.reward(payout: true)); f.bind()
        XCTAssertTrue(f.descendants(DetailsTriangularedView.self).filter { $0.subtitle == "Bob" }.isEmpty)
    }

    func testSelectingPayoutForwardsOnlyWhenItIsNotAlreadySelected() throws {
        let f = try StakingAmountScreenFixture(); f.bind(reward: f.reward())
        try f.payout().sendActions(for: .touchUpInside)
        f.bind(reward: f.reward(payout: true)); try f.payout().sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.events, ["setup", "payout"])
    }

    func testSelectingRestakeForwardsOnlyWhenItIsNotAlreadySelected() throws {
        let f = try StakingAmountScreenFixture(); f.bind(reward: f.reward(payout: true))
        try f.restake().sendActions(for: .touchUpInside)
        f.bind(reward: f.reward()); try f.restake().sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.events, ["setup", "restake"])
    }

    func testNativeLearnMoreActionReachesPresenter() throws {
        let f = try StakingAmountScreenFixture()
        try f.control(DetailsTriangularedView.self, action: "actionLearnPayout").sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.events, ["setup", "learn"])
    }

    func testLocalizationRebindPreservesCurrentInputAndRewardSelection() throws {
        let f = try StakingAmountScreenFixture(); let model = f.amount(17); f.bind(reward: f.reward(payout: true))
        f.screen.applyLocalization(); f.screen.viewDidLayoutSubviews()
        XCTAssertEqual(try f.input().textField.text, model.displayAmount)
        XCTAssertTrue(try f.payout().isSelected)
        XCTAssertEqual(f.descendants(DetailsTriangularedView.self).filter { $0.subtitle == "Bob" }.count, 1)
        XCTAssertEqual(f.output.events, ["setup"])
    }
}
