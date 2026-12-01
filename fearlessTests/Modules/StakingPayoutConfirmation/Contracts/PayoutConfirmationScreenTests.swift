import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PayoutConfirmationScreenTests: XCTestCase {
    var presenter: PayoutConfirmationScreenPresenter!
    var controller: StakingPayoutConfirmationViewController!
    var window: UIWindow!

    override func setUpWithError() throws {
        presenter = PayoutConfirmationScreenPresenter()
        controller = try StakingPayoutConfirmationViewController(presenter: presenter, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller; window.makeKeyAndVisible()
        controller.loadViewIfNeeded(); window.layoutIfNeeded()
    }

    override func tearDown() {
        window.isHidden = true; window.rootViewController = nil
        controller = nil; presenter = nil; window = nil
        super.tearDown()
    }

    func model(name: String? = "Reviewed rewards wallet", address: String = "reviewed-owner") -> StakingPayoutConfirmationViewModel {
        StakingPayoutConfirmationViewModel(
            senderAddress: address, senderIcon: nil, senderName: name, amount: nil,
            amountString: LocalizableResource { $0.languageCode == "de" ? "12,34 TST" : "12.34 TST" }
        )
    }

    func relayRows(twoAccounts: Bool = false) -> [LocalizableResource<PayoutConfirmViewModel>] {
        let f = PayoutConfirmationFixture(); let state = f.relay()
        state.didRecieve(account: f.data.validation.account(), rewardAmount: Decimal(1234) / 100)
        state.didReceiveRewardDestination(result: .success(twoAccounts ? .payout(account: DisplayAddress(address: "reviewed-recipient", username: "Rewards")) : .restake))
        return f.relayFactory().createPayoutConfirmViewModel(viewModelState: state, priceData: nil)
    }

    func testMountedScreenSetsUpOnceAndRoutesConfirmAndBack() {
        XCTAssertEqual(presenter.events, ["setup"])
        controller.rootView.networkFeeFooterView.actionButton.sendActions(for: .touchUpInside)
        controller.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.events, ["setup", "proceed", "back"])
    }

    func testRealRelayFactoryRowsUseTheirNativeCellTypes() {
        controller.didRecieve(viewModel: relayRows()); controller.didReceive(singleViewModel: nil)
        let table = controller.rootView.tableView
        XCTAssertEqual(controller.tableView(table, numberOfRowsInSection: 0), 3)
        XCTAssertTrue(controller.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0)) is AccountInfoTableViewCell)
        XCTAssertTrue(controller.tableView(table, cellForRowAt: IndexPath(row: 1, section: 0)) is StakingPayoutLabelTableCell)
        XCTAssertTrue(controller.tableView(table, cellForRowAt: IndexPath(row: 2, section: 0)) is StakingPayoutRewardTableCell)
        XCTAssertEqual(controller.tableView(table, heightForRowAt: IndexPath(row: 0, section: 0)), 82)
        XCTAssertEqual(controller.tableView(table, heightForRowAt: IndexPath(row: 1, section: 0)), 48)
    }

    func testLastAccountRowAloneReceivesTheSectionSpacing() {
        controller.didRecieve(viewModel: relayRows(twoAccounts: true))
        let table = controller.rootView.tableView
        XCTAssertEqual(controller.tableView(table, heightForRowAt: IndexPath(row: 0, section: 0)), 66)
        XCTAssertEqual(controller.tableView(table, heightForRowAt: IndexPath(row: 1, section: 0)), 82)
        XCTAssertEqual(controller.tableView(table, heightForRowAt: IndexPath(row: 2, section: 0)), 48)
    }

    func testMountedAccountCellActionRoutesItsExactReviewedAddress() throws {
        controller.didRecieve(viewModel: relayRows(twoAccounts: true)); controller.didReceive(singleViewModel: nil)
        window.layoutIfNeeded(); controller.rootView.tableView.layoutIfNeeded()
        let cell = try XCTUnwrap(controller.rootView.tableView.cellForRow(at: IndexPath(row: 1, section: 0)) as? AccountInfoTableViewCell)
        controller.accountInfoCellDidReceiveAction(cell)
        XCTAssertEqual(presenter.accounts.map(\.address), ["reviewed-recipient"])
    }

    func testPoolReviewShowsSingleClaimAndHidesRelayTableAndDuplicateFee() {
        controller.didReceive(singleViewModel: model())
        let root = controller.rootView
        XCTAssertTrue(root.tableView.isHidden); XCTAssertFalse(root.contentView.isHidden)
        XCTAssertTrue(root.networkFeeFooterView.networkFeeView?.isHidden == true)
        XCTAssertTrue(root.collatorView.isHidden)
        XCTAssertEqual(root.accountView.valueTop.text, "Reviewed rewards wallet")
        XCTAssertEqual(root.accountView.valueBottom.text, "reviewed-owner")
        XCTAssertEqual(root.amountView.valueTop.text, "12.34 TST")
    }

    func testReturningToRelayModeRestoresTableAndFooterFee() {
        controller.didReceive(singleViewModel: model()); controller.didReceive(singleViewModel: nil)
        XCTAssertFalse(controller.rootView.tableView.isHidden)
        XCTAssertTrue(controller.rootView.contentView.isHidden)
        XCTAssertTrue(controller.rootView.networkFeeFooterView.networkFeeView?.isHidden == false)
    }

    func testUnnamedReplacementAccountCannotKeepPriorWalletName() {
        controller.didReceive(singleViewModel: model())
        controller.didReceive(singleViewModel: model(name: nil, address: "replacement-owner"))
        XCTAssertNil(controller.rootView.accountView.valueTop.text)
        XCTAssertEqual(controller.rootView.accountView.valueBottom.text, "replacement-owner")
    }

    func testLocaleChangeRefreshesCurrentPoolAmountAndTitles() throws {
        XCTAssertEqual(controller.rootView.navigationBar.titleLabel.text, R.string.localizable.commonConfirmTitle(preferredLanguages: ["en"]))
        controller.didReceive(singleViewModel: model())
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de")); controller.applyLocalization()
        XCTAssertEqual(controller.rootView.amountView.valueTop.text, "12,34 TST")
        XCTAssertEqual(controller.rootView.accountView.titleLabel.text, R.string.localizable.commonAccount(preferredLanguages: ["de"]))
        XCTAssertEqual(controller.title, R.string.localizable.commonConfirmTitle(preferredLanguages: ["de"]))
        XCTAssertEqual(controller.rootView.navigationBar.titleLabel.text, R.string.localizable.commonConfirmTitle(preferredLanguages: ["de"]))
    }

    func testRealFeeResourcesClearAndRestoreTheNativeLoadingState() throws {
        let f = PayoutConfirmationFixture()
        controller.didReceive(singleViewModel: nil)
        controller.didReceive(feeViewModel: f.balanceFactory.balanceFromPrice(Decimal(125) / 100, priceData: nil, usageCase: .detailsCrypto))
        let fee = try XCTUnwrap(controller.rootView.networkFeeFooterView.networkFeeView)
        XCTAssertTrue(try XCTUnwrap(fee.tokenLabel.text).contains("1.25")); XCTAssertFalse(fee.activityIndicator.isAnimating)
        controller.didReceive(feeViewModel: nil)
        XCTAssertNil(fee.tokenLabel.text); XCTAssertTrue(fee.activityIndicator.isAnimating)
        controller.didReceive(feeViewModel: f.balanceFactory.balanceFromPrice(Decimal(250) / 100, priceData: nil, usageCase: .detailsCrypto))
        XCTAssertTrue(try XCTUnwrap(fee.tokenLabel.text).contains("2.5")); XCTAssertFalse(fee.activityIndicator.isAnimating)
    }

    func testPoolConfirmationButtonRemainsInsideMountedViewport() {
        controller.didReceive(singleViewModel: model()); window.layoutIfNeeded()
        let root = controller.rootView
        XCTAssertGreaterThan(root.networkFeeFooterView.bounds.height, 0)
        XCTAssertGreaterThan(root.networkFeeFooterView.actionButton.bounds.width, 0)
        XCTAssertLessThanOrEqual(root.contentView.frame.maxY, root.networkFeeFooterView.frame.minY + 1)
        XCTAssertLessThanOrEqual(root.networkFeeFooterView.frame.maxY, root.bounds.height + 1)
    }
}
