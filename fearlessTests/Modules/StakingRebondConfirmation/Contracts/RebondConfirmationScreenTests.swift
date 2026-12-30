import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class RebondConfirmationScreenTests: XCTestCase {
    var presenter: RebondConfirmationScreenPresenter!
    var controller: StakingRebondConfirmationViewController!
    var window: UIWindow!

    override func setUpWithError() throws {
        presenter = RebondConfirmationScreenPresenter()
        controller = try StakingRebondConfirmationViewController(presenter: presenter, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller; window.makeKeyAndVisible()
        controller.loadViewIfNeeded(); window.layoutIfNeeded()
    }

    override func tearDown() {
        window.isHidden = true; window.rootViewController = nil
        controller = nil; presenter = nil; window = nil
        super.tearDown()
    }

    func model(name: String? = "Reviewed wallet", address: String = "synthetic-owner") -> StakingRebondConfirmationViewModel {
        StakingRebondConfirmationViewModel(
            senderAddress: address,
            senderIcon: nil,
            senderName: name,
            amount: LocalizableResource { $0.languageCode == "de" ? "12,34" : "12.34" }
        )
    }

    func testNativeScreenSetsUpOnceAndRoutesConfirmAndAccountActions() {
        XCTAssertEqual(presenter.events, ["setup"])
        controller.rootView.networkFeeFooterView.actionButton.sendActions(for: .touchUpInside)
        controller.rootView.accountView.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.events, ["setup", "confirm", "account"])
    }

    func testReviewRendersNameAmountAndReadOnlyAmountField() {
        controller.didReceiveConfirmation(viewModel: model())
        XCTAssertEqual(controller.rootView.accountView.subtitle, "Reviewed wallet")
        XCTAssertEqual(controller.rootView.accountView.subtitleLabel?.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(controller.rootView.amountView.inputFieldText, "12.34")
        XCTAssertFalse(controller.rootView.amountView.isUserInteractionEnabled)
    }

    func testReplacingNamedAccountWithAddressClearsOldNameAndChangesTruncation() {
        controller.didReceiveConfirmation(viewModel: model())
        controller.didReceiveConfirmation(viewModel: model(name: nil, address: "replacement-owner"))
        XCTAssertEqual(controller.rootView.accountView.subtitle, "replacement-owner")
        XCTAssertEqual(controller.rootView.accountView.subtitleLabel?.lineBreakMode, .byTruncatingMiddle)
    }

    func testLocaleChangeRefreshesAmountAndAllVisibleTitles() throws {
        controller.didReceiveConfirmation(viewModel: model())
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de")); controller.applyLocalization()
        XCTAssertEqual(controller.rootView.amountView.inputFieldText, "12,34")
        XCTAssertEqual(controller.title, R.string.localizable.commonConfirmTitle(preferredLanguages: ["de"]))
        XCTAssertEqual(controller.rootView.accountView.title, R.string.localizable.commonAccount(preferredLanguages: ["de"]))
        XCTAssertEqual(controller.rootView.networkFeeFooterView.actionButton.imageWithTitleView?.title, R.string.localizable.commonConfirm(preferredLanguages: ["de"]))
    }

    func testRealFactoryAssetAndFeeRenderThenMissingQuoteStartsLoading() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready()
        try controller.didReceiveConfirmation(viewModel: XCTUnwrap(f.factory.createViewModel(viewModelState: f.state)))
        try controller.didReceiveAsset(viewModel: XCTUnwrap(f.factory.createAssetBalanceViewModel(viewModelState: f.state, priceData: nil)))
        controller.didReceiveFee(viewModel: f.factory.createFeeViewModel(viewModelState: f.state, priceData: nil))
        XCTAssertEqual(controller.rootView.amountView.symbol, "TST")
        XCTAssertEqual(controller.rootView.amountView.inputFieldText, "7")
        let fee = try XCTUnwrap(controller.rootView.networkFeeFooterView.networkFeeView)
        XCTAssertTrue(try XCTUnwrap(fee.tokenLabel.text).contains("1.25")); XCTAssertFalse(fee.activityIndicator.isAnimating)
        controller.didReceiveFee(viewModel: nil)
        XCTAssertNil(fee.tokenLabel.text); XCTAssertTrue(fee.activityIndicator.isAnimating)
        f.state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 250)))
        controller.didReceiveFee(viewModel: f.factory.createFeeViewModel(viewModelState: f.state, priceData: nil))
        XCTAssertTrue(try XCTUnwrap(fee.tokenLabel.text).contains("2.5")); XCTAssertFalse(fee.activityIndicator.isAnimating)
    }

    func testMountedLayoutKeepsConfirmationActionInsideViewport() {
        window.layoutIfNeeded()
        let root = controller.rootView
        XCTAssertGreaterThan(root.networkFeeFooterView.bounds.height, 0)
        XCTAssertGreaterThan(root.networkFeeFooterView.actionButton.bounds.width, 0)
        XCTAssertLessThanOrEqual(root.stackView.frame.maxY, root.networkFeeFooterView.frame.minY + 1)
        XCTAssertLessThanOrEqual(root.networkFeeFooterView.frame.maxY, root.bounds.height + 1)
    }
}
