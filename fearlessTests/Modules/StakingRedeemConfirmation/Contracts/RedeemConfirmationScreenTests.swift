import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class RedeemConfirmationScreenTests: XCTestCase {
    var presenter: RedeemConfirmationScreenPresenter!
    var controller: StakingRedeemConfirmationViewController!
    var window: UIWindow!

    override func setUpWithError() throws {
        presenter = RedeemConfirmationScreenPresenter()
        controller = try StakingRedeemConfirmationViewController(presenter: presenter, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller; window.makeKeyAndVisible()
        controller.loadViewIfNeeded(); window.layoutIfNeeded()
    }

    override func tearDown() {
        window.isHidden = true; window.rootViewController = nil
        controller = nil; presenter = nil; window = nil
        super.tearDown()
    }

    func model(name: String? = "Reviewed wallet", address: String = "synthetic-owner", collator: String? = nil) -> StakingRedeemConfirmationViewModel {
        StakingRedeemConfirmationViewModel(
            senderAddress: address, senderIcon: nil, senderName: name, stakeAmountViewModel: nil,
            amountString: LocalizableResource { $0.languageCode == "de" ? "12,34" : "12.34" },
            title: LocalizableResource { $0.languageCode == "de" ? "Prüfen" : "Review redemption" },
            collatorName: collator, collatorIcon: nil
        )
    }

    func testNativeScreenConnectsPresenterOnceAndBackRoutesOnce() {
        XCTAssertEqual(presenter.events, ["setup"])
        controller.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.events, ["setup", "back"])
    }

    func testNativeConfirmButtonRoutesOneActionPerTap() {
        controller.rootView.networkFeeFooterView.actionButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.events, ["setup", "confirm"])
    }

    func testCurrentConfirmationRendersExactOwnerAmountAndOptionalCollator() {
        controller.didReceiveConfirmation(viewModel: model(collator: "Reviewed collator"))
        let root = controller.rootView
        XCTAssertEqual(root.accountView.valueTop.text, "Reviewed wallet")
        XCTAssertEqual(root.accountView.valueBottom.text, "synthetic-owner")
        XCTAssertEqual(root.amountView.valueTop.text, "12.34")
        XCTAssertEqual(root.collatorView.valueTop.text, "Reviewed collator")
        XCTAssertFalse(root.collatorView.isHidden); XCTAssertTrue(root.stakeAmountView.isHidden)
    }

    func testReplacementConfirmationClearsOldNameAndCollator() {
        controller.didReceiveConfirmation(viewModel: model(collator: "Old collator"))
        controller.didReceiveConfirmation(viewModel: model(name: nil, address: "replacement-owner"))
        XCTAssertNil(controller.rootView.accountView.valueTop.text)
        XCTAssertEqual(controller.rootView.accountView.valueBottom.text, "replacement-owner")
        XCTAssertTrue(controller.rootView.collatorView.isHidden)
    }

    func testHintsReplaceOldNativeRowsAndCanBecomeEmpty() {
        controller.didReceiveHints(viewModel: LocalizableResource { _ in [TitleIconViewModel(title: "Old hint", icon: nil)] })
        let old = controller.rootView.hintViews
        controller.didReceiveHints(viewModel: LocalizableResource { _ in [TitleIconViewModel(title: "Current hint", icon: nil), TitleIconViewModel(title: "Second hint", icon: nil)] })
        XCTAssertEqual(controller.rootView.hintViews.compactMap { ($0 as? IconDetailsView)?.detailsLabel.text }, ["Current hint", "Second hint"])
        XCTAssertTrue(old.allSatisfy { $0.superview == nil })
        controller.didReceiveHints(viewModel: LocalizableResource { _ in [] })
        XCTAssertTrue(controller.rootView.hintViews.isEmpty)
    }

    func testLocaleChangeRefreshesVisibleAmountAndConfirmationTitle() throws {
        controller.didReceiveConfirmation(viewModel: model())
        XCTAssertEqual(controller.rootView.navigationBar.titleLabel.text, "Review redemption")
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de")); controller.applyLocalization()
        XCTAssertEqual(controller.rootView.navigationBar.titleLabel.text, "Prüfen")
        XCTAssertEqual(controller.rootView.amountView.valueTop.text, "12,34")
        XCTAssertEqual(controller.rootView.locale.languageCode, "de")
        XCTAssertEqual(controller.rootView.accountView.titleLabel.text, R.string.localizable.commonAccount(preferredLanguages: ["de"]))
    }

    func testLocaleChangeRefreshesAlreadyVisibleHints() throws {
        controller.didReceiveHints(viewModel: LocalizableResource { locale in [TitleIconViewModel(title: locale.languageCode == "de" ? "Aktueller Hinweis" : "Current hint", icon: nil)] })
        XCTAssertEqual((controller.rootView.hintViews.first as? IconDetailsView)?.detailsLabel.text, "Current hint")
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de")); controller.applyLocalization()
        XCTAssertEqual((controller.rootView.hintViews.first as? IconDetailsView)?.detailsLabel.text, "Aktueller Hinweis")
    }

    func testRealFactoryResourcesRenderAssetFeeAndStakeReview() throws {
        let f = try RedeemConfirmationPresentationFixture(); f.ready()
        try controller.didReceiveConfirmation(viewModel: XCTUnwrap(f.factory.buildViewModel(viewModelState: f.state)))
        try controller.didReceiveAsset(viewModel: XCTUnwrap(f.factory.buildAssetViewModel(viewModelState: f.state, priceData: nil)))
        let balance = BalanceViewModelFactory(targetAssetInfo: f.data.data.asset.asset.displayInfo, selectedMetaAccount: f.data.data.wallet)
        controller.didReceiveFee(viewModel: balance.balanceFromPrice(Decimal(125) / 100, priceData: nil, usageCase: .detailsCrypto))
        XCTAssertFalse(controller.rootView.stakeAmountView.isHidden)
        XCTAssertEqual(controller.rootView.amountView.valueTop.text, "5")
        XCTAssertTrue(try XCTUnwrap(controller.rootView.feeView.valueTop.text).contains("1.25"))
        controller.didReceiveFee(viewModel: nil)
        XCTAssertEqual(controller.rootView.feeView.valueTop.alpha, 0)
        XCTAssertEqual(controller.rootView.feeView.valueBottom.alpha, 0)
        controller.didReceiveFee(viewModel: balance.balanceFromPrice(Decimal(250) / 100, priceData: nil, usageCase: .detailsCrypto))
        XCTAssertEqual(controller.rootView.feeView.valueTop.alpha, 1)
        XCTAssertTrue(try XCTUnwrap(controller.rootView.feeView.valueTop.text).contains("2.5"))
    }

    func testMountedLayoutKeepsConfirmationActionBelowScrollableContent() {
        window.layoutIfNeeded()
        let root = controller.rootView
        XCTAssertGreaterThan(root.networkFeeFooterView.bounds.height, 0)
        XCTAssertGreaterThan(root.networkFeeFooterView.actionButton.bounds.width, 0)
        XCTAssertLessThanOrEqual(root.contentView.frame.maxY, root.networkFeeFooterView.frame.minY + 1)
        XCTAssertLessThanOrEqual(root.networkFeeFooterView.frame.maxY, root.bounds.height + 1)
    }
}
