import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class BondMoreConfirmationScreenTests: XCTestCase {
    var presenter: BondMoreConfirmationScreenPresenter!
    var controller: StakingBondMoreConfirmationVC!
    var window: UIWindow!

    override func setUpWithError() throws {
        presenter = BondMoreConfirmationScreenPresenter()
        controller = try StakingBondMoreConfirmationVC(presenter: presenter, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller; window.makeKeyAndVisible()
        controller.loadViewIfNeeded(); window.layoutIfNeeded()
    }

    override func tearDown() {
        window.isHidden = true; window.rootViewController = nil
        controller = nil; presenter = nil; window = nil
        super.tearDown()
    }

    func testMountedScreenSetsUpOnceAndRoutesNativeConfirmAndBack() {
        XCTAssertEqual(presenter.events, ["setup"])
        controller.rootView.networkFeeFooterView.actionButton.sendActions(for: .touchUpInside)
        controller.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.events, ["setup", "confirm", "back"])
    }

    func testActualPoolFactoryRendersReviewedWalletAndStakeAmount() throws {
        let f = BondMoreConfirmationFixture(); let factory = f.factory(.pool)
        let model = try XCTUnwrap(factory.createViewModel(account: f.data.wallet, amount: f.amount, state: f.pool(), locale: Locale(identifier: "en_US"), priceData: nil))
        controller.didReceiveConfirmation(viewModel: model)
        let root = controller.rootView
        XCTAssertEqual(root.accountView.valueTop.text, f.data.wallet.name)
        XCTAssertEqual(root.accountView.valueBottom.text, model.accountViewModel?.subtitle)
        XCTAssertTrue(try XCTUnwrap(root.amountView.valueTop.text).contains("12.34"))
        XCTAssertTrue(try XCTUnwrap(root.stakeAmountView.amountLabel.attributedText?.string).contains("12.34"))
        XCTAssertTrue(root.collatorView.isHidden)
    }

    func testSwitchingFromParachainToPoolHidesThePriorCollatorRow() throws {
        let f = BondMoreConfirmationFixture(); let para = f.factory(.delegator); let pool = f.factory(.pool)
        try controller.didReceiveConfirmation(viewModel: XCTUnwrap(para.createViewModel(account: f.data.wallet, amount: f.amount, state: f.parachain(), locale: Locale(identifier: "en_US"), priceData: nil)))
        XCTAssertFalse(controller.rootView.collatorView.isHidden)
        try controller.didReceiveConfirmation(viewModel: XCTUnwrap(pool.createViewModel(account: f.data.wallet, amount: f.amount, state: f.pool(), locale: Locale(identifier: "en_US"), priceData: nil)))
        XCTAssertTrue(controller.rootView.collatorView.isHidden)
        XCTAssertEqual(controller.rootView.accountView.valueTop.alpha, 1)
    }

    func testNilFeeHidesOldTextUntilTheReplacementQuoteArrives() throws {
        let f = BondMoreConfirmationFixture()
        controller.didReceiveFee(viewModel: f.balanceFactory.balanceFromPrice(Decimal(125) / 100, priceData: nil, usageCase: .detailsCrypto))
        let fee = controller.rootView.feeView
        XCTAssertTrue(try XCTUnwrap(fee.valueTop.text).contains("1.25")); XCTAssertEqual(fee.valueTop.alpha, 1)
        controller.didReceiveFee(viewModel: nil)
        XCTAssertEqual(fee.valueTop.alpha, 0); XCTAssertEqual(fee.valueBottom.alpha, 0)
        controller.didReceiveFee(viewModel: f.balanceFactory.balanceFromPrice(Decimal(250) / 100, priceData: nil, usageCase: .detailsCrypto))
        XCTAssertTrue(try XCTUnwrap(fee.valueTop.text).contains("2.5")); XCTAssertEqual(fee.valueTop.alpha, 1)
    }

    func testLocaleChangeRefreshesStoredStakeResourceAndNativeTitles() throws {
        let f = BondMoreConfirmationFixture(); let factory = f.factory(.pool)
        let model = try XCTUnwrap(factory.createViewModel(account: f.data.wallet, amount: f.amount, state: f.pool(), locale: Locale(identifier: "en_US"), priceData: nil))
        controller.didReceiveConfirmation(viewModel: model)
        XCTAssertEqual(controller.rootView.navigationBar.titleLabel.text, R.string.localizable.commonConfirmTitle(preferredLanguages: ["en"]))
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de")); controller.applyLocalization()
        XCTAssertTrue(try XCTUnwrap(controller.rootView.stakeAmountView.amountLabel.attributedText?.string).contains("12,34"))
        XCTAssertEqual(controller.rootView.navigationBar.titleLabel.text, R.string.localizable.commonConfirmTitle(preferredLanguages: ["de"]))
        XCTAssertEqual(controller.rootView.accountView.titleLabel.text, R.string.localizable.commonAccount(preferredLanguages: ["de"]))
    }

    func testReplacementAccountWithoutNameHidesThePreviousName() {
        let first = StakingBondMoreConfirmViewModel(accountViewModel: TitleMultiValueViewModel(title: "First wallet", subtitle: "first-address"), amountViewModel: nil, collatorViewModel: nil, senderIcon: nil, amount: nil, collatorIcon: nil)
        let second = StakingBondMoreConfirmViewModel(accountViewModel: TitleMultiValueViewModel(title: nil, subtitle: "replacement-address"), amountViewModel: nil, collatorViewModel: nil, senderIcon: nil, amount: nil, collatorIcon: nil)
        controller.didReceiveConfirmation(viewModel: first); controller.didReceiveConfirmation(viewModel: second)
        XCTAssertTrue(controller.rootView.accountView.valueTop.isHidden)
        XCTAssertEqual(controller.rootView.accountView.valueBottom.text, "replacement-address")
        XCTAssertFalse(controller.rootView.accountView.valueBottom.isHidden)
    }

    func testConfirmationActionRemainsInsideTheMountedViewport() {
        window.layoutIfNeeded()
        let root = controller.rootView
        XCTAssertGreaterThan(root.networkFeeFooterView.bounds.height, 0)
        XCTAssertGreaterThan(root.networkFeeFooterView.actionButton.bounds.width, 0)
        XCTAssertLessThanOrEqual(root.contentView.frame.maxY, root.networkFeeFooterView.frame.minY + 1)
        XCTAssertLessThanOrEqual(root.networkFeeFooterView.frame.maxY, root.bounds.height + 1)
    }
}
