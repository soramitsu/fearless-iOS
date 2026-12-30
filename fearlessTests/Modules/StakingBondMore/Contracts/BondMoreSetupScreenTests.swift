import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BondMoreSetupScreenTests: XCTestCase {
    var presenter: BondMoreSetupScreenPresenter!
    var controller: StakingBondMoreViewController!
    var window: UIWindow!
    var data: BondMoreSetupFixture!

    override func setUpWithError() throws {
        data = BondMoreSetupFixture(); presenter = BondMoreSetupScreenPresenter()
        controller = try StakingBondMoreViewController(presenter: presenter, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller; window.makeKeyAndVisible()
        controller.loadViewIfNeeded(); window.layoutIfNeeded()
    }

    override func tearDown() {
        window.isHidden = true; window.rootViewController = nil
        controller = nil; presenter = nil; window = nil; data = nil
        super.tearDown()
    }

    @discardableResult
    func amount(_ value: Decimal) -> IAmountInputViewModel {
        let model = data.balanceFactory.createBalanceInputViewModel(value).value(for: Locale(identifier: "en_US"))
        controller.didReceiveInput(viewModel: LocalizableResource { _ in model })
        return model
    }

    func fee(_ value: Decimal) -> LocalizableResource<NetworkFeeFooterViewModelProtocol> {
        NetworkFeeViewModelFactory().createViewModel(from: data.balanceFactory.balanceFromPrice(value, priceData: nil, usageCase: .detailsCrypto))
    }

    func testMountedScreenSetsUpOnceAndRoutesNativeContinueAndBack() {
        controller.loadViewIfNeeded(); amount(12)
        controller.rootView.networkFeeFooterView.actionButton.sendActions(for: .touchUpInside)
        controller.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.events, ["setup", "continue", "back"])
    }

    func testZeroAmountDisablesContinueAndPositiveInputEnablesIt() {
        amount(0); XCTAssertFalse(controller.rootView.networkFeeFooterView.actionButton.isEnabled)
        amount(12); XCTAssertTrue(controller.rootView.networkFeeFooterView.actionButton.isEnabled)
    }

    func testNativeInputBindsExactDisplayWithoutSendingAnEdit() {
        let model = amount(Decimal(1234) / 100)
        XCTAssertEqual(controller.rootView.amountInputView.textField.text, model.displayAmount)
        XCTAssertTrue(presenter.amounts.isEmpty)
        XCTAssertTrue(controller.rootView.amountInputView.textField.delegate === controller)
        XCTAssertEqual(controller.rootView.amountInputView.textField.keyboardType, .decimalPad)
    }

    func testEditingNativeFieldChangesRealModelAndPresenterAmount() {
        let model = amount(12)
        let accepted = controller.textField(controller.rootView.amountInputView.textField, shouldChangeCharactersIn: NSRange(location: 0, length: (model.displayAmount as NSString).length), replacementString: "25.5")
        XCTAssertFalse(accepted); XCTAssertEqual(presenter.amounts, [Decimal(255) / 10])
        XCTAssertEqual(controller.rootView.amountInputView.textField.text, model.displayAmount)
    }

    func testReplacingInputDetachesOldObserverAndKeepsCurrentEdits() {
        let old = amount(12); let current = amount(23)
        old.didUpdateAmount(to: 90)
        XCTAssertTrue(presenter.amounts.isEmpty)
        XCTAssertEqual(controller.rootView.amountInputView.textField.text, current.displayAmount)
        current.didUpdateAmount(to: 0)
        XCTAssertEqual(presenter.amounts, [0]); XCTAssertFalse(controller.rootView.networkFeeFooterView.actionButton.isEnabled)
    }

    func testNativePercentageToolbarRoutesAllFourExactFractions() throws {
        let toolbar = try XCTUnwrap(controller.rootView.amountInputView.textField.inputAccessoryView as? AmountInputAccessoryView)
        toolbar.actionSelect25(); toolbar.actionSelect50(); toolbar.actionSelect75(); toolbar.actionSelect100()
        XCTAssertEqual(presenter.percentages, [0.25, 0.5, 0.75, 1])
    }

    func testDoneToolbarDoesNotChangeAmountOrPercentage() throws {
        amount(12)
        let toolbar = try XCTUnwrap(controller.rootView.amountInputView.textField.inputAccessoryView as? AmountInputAccessoryView)
        toolbar.actionSelectDone(); XCTAssertTrue(presenter.percentages.isEmpty); XCTAssertTrue(presenter.amounts.isEmpty)
    }

    func testRemovingHintHidesPreviouslyVisibleText() {
        controller.didReceiveHints(viewModel: LocalizableResource { _ in "Current hint" })
        XCTAssertFalse(controller.rootView.hintView.isHidden)
        controller.didReceiveHints(viewModel: nil); XCTAssertTrue(controller.rootView.hintView.isHidden)
    }

    func testFeeRemovalHidesOldQuoteAndNewQuoteReplacesIt() throws {
        controller.didReceiveFee(viewModel: fee(Decimal(125) / 100))
        let view = try XCTUnwrap(controller.rootView.networkFeeFooterView.networkFeeView)
        XCTAssertTrue(try XCTUnwrap(view.tokenLabel.text).contains("1.25")); XCTAssertFalse(view.activityIndicator.isAnimating)
        controller.didReceiveFee(viewModel: nil); XCTAssertNil(view.tokenLabel.text); XCTAssertTrue(view.activityIndicator.isAnimating)
        controller.didReceiveFee(viewModel: fee(Decimal(250) / 100))
        XCTAssertTrue(try XCTUnwrap(view.tokenLabel.text).contains("2.5")); XCTAssertFalse(view.activityIndicator.isAnimating)
    }

    func testLocaleChangeReformatsStoredFeeResource() throws {
        controller.didReceiveFee(viewModel: fee(Decimal(125) / 100))
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de")); controller.applyLocalization()
        let view = try XCTUnwrap(controller.rootView.networkFeeFooterView.networkFeeView)
        XCTAssertTrue(try XCTUnwrap(view.tokenLabel.text).contains("1,25"))
    }

    func testMountedContinueRemainsBelowScrollableFormAndInsideViewport() {
        window.layoutIfNeeded(); let root = controller.rootView
        XCTAssertGreaterThan(root.networkFeeFooterView.actionButton.bounds.width, 0)
        XCTAssertGreaterThan(root.networkFeeFooterView.bounds.height, 0)
        XCTAssertLessThanOrEqual(root.contentView.frame.maxY, root.networkFeeFooterView.frame.minY + 1)
        XCTAssertLessThanOrEqual(root.networkFeeFooterView.frame.maxY, root.bounds.height + 1)
    }
}
