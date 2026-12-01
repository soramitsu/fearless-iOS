import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ValidatorConfirmationScreenTests: XCTestCase {
    var presenter: ValidatorConfirmationScreenPresenter!
    var controller: SelectValidatorsConfirmViewController!
    var window: UIWindow!
    private var retainedFixtures: [ValidatorConfirmationFixture] = []
    private var retainedFactories: [SelectValidatorsConfirmViewModelFactoryProtocol] = []
    private func retainedFactory(_ fixture: ValidatorConfirmationFixture, _ mode: SelectConfirmStateFixture.Mode) -> SelectValidatorsConfirmViewModelFactoryProtocol {
        let factory = fixture.factory(mode)
        retainedFixtures.append(fixture); retainedFactories.append(factory)
        return factory
    }

    override func setUpWithError() throws {
        presenter = ValidatorConfirmationScreenPresenter()
        let formatter = NumberFormatter(); formatter.numberStyle = .decimal; formatter.locale = Locale(identifier: "en_US")
        controller = try SelectValidatorsConfirmViewController(presenter: presenter, quantityFormatter: formatter, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller; window.makeKeyAndVisible()
        controller.loadViewIfNeeded(); window.layoutIfNeeded()
    }

    override func tearDown() {
        window.isHidden = true; window.rootViewController = nil
        controller = nil; presenter = nil; window = nil
        retainedFactories.removeAll(); retainedFixtures.removeAll()
        super.tearDown()
    }

    func publish(_ mode: SelectConfirmStateFixture.Mode) throws {
        let f = ValidatorConfirmationFixture(); let h = try f.ready(mode)
        try controller.didReceive(confirmationViewModel: XCTUnwrap(retainedFactory(f, mode).buildViewModel(viewModelState: h.state)))
        window.layoutIfNeeded()
    }

    func testMountedScreenSetsUpOnceAndWaitsForAssetBeforeEnablingConfirm() throws {
        XCTAssertEqual(presenter.events, ["setup"])
        XCTAssertFalse(controller.rootView.networkFeeFooterView.actionButton.isEnabled)
        let f = ValidatorConfirmationFixture(); let h = try f.ready(.relayInitiated)
        try controller.didReceive(assetViewModel: XCTUnwrap(retainedFactory(f, .relayInitiated).buildAssetBalanceViewModel(viewModelState: h.state, priceData: nil, balance: 100)))
        XCTAssertTrue(controller.rootView.networkFeeFooterView.actionButton.isEnabled)
        controller.rootView.networkFeeFooterView.actionButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.events, ["setup", "proceed"])
    }

    func testActualInitiatedRelayModelRendersWalletAmountAndValidatorCount() throws {
        let f = ValidatorConfirmationFixture(); let h = try f.ready(.relayInitiated)
        try controller.didReceive(confirmationViewModel: XCTUnwrap(retainedFactory(f, .relayInitiated).buildViewModel(viewModelState: h.state)))
        let r = controller.rootView
        XCTAssertEqual(r.mainAccountView.valueTop.text, f.data.wallet.name)
        XCTAssertEqual(r.mainAccountView.valueBottom.text, f.data.wallet.fetch(for: f.data.asset.chain.accountRequest())?.toAddress())
        XCTAssertTrue(try XCTUnwrap(r.amountView.valueTop.text).contains("12.34"))
        XCTAssertFalse(r.amountView.isHidden); XCTAssertFalse(r.validatorsView.isHidden)
        XCTAssertEqual(r.validatorsView.valueLabel.text, R.string.localizable.stakingValidatorInfoNominators("2", "16"))
    }

    func testExistingFlowHidesAdditionalBondAmount() throws {
        try publish(.relayExisting)
        XCTAssertTrue(controller.rootView.amountView.isHidden)
        XCTAssertEqual(controller.rootView.mainAccountView.valueTop.text, "Test")
    }

    func testParachainCollatorIsActuallyMountedWithVisibleGeometry() throws {
        try publish(.parachain)
        let row = controller.rootView.selectedCollatorView
        XCTAssertFalse(row.isHidden); XCTAssertEqual(row.valueTop.text, "collator")
        XCTAssertTrue(row.isDescendant(of: controller.rootView))
        XCTAssertGreaterThan(row.bounds.height, 0); XCTAssertGreaterThan(row.bounds.width, 0)
    }

    func testReturningFromParachainRestoresValidatorRow() throws {
        try publish(.parachain); XCTAssertTrue(controller.rootView.validatorsView.isHidden)
        try publish(.relayInitiated)
        XCTAssertFalse(controller.rootView.validatorsView.isHidden)
        XCTAssertTrue(controller.rootView.selectedCollatorView.isHidden)
    }

    func testPayoutAccountShowsSeparateRecipientAndRestakeRemovesIt() throws {
        let f = ValidatorConfirmationFixture(); let s = f.data.relayInitiated(payout: true); f.data.setup(s.didSetup)
        try controller.didReceive(confirmationViewModel: XCTUnwrap(retainedFactory(f, .relayInitiated).buildViewModel(viewModelState: s)))
        let row = try XCTUnwrap(controller.rootView.payoutAccountView)
        XCTAssertEqual(row.valueTop.text, "Separate recipient"); XCTAssertEqual(row.valueBottom.text, f.data.payout.toAddress())
        XCTAssertTrue(row.isDescendant(of: controller.rootView)); XCTAssertFalse(row.isHidden)
        try publish(.relayInitiated)
        XCTAssertNil(controller.rootView.payoutAccountView); XCTAssertNil(row.superview)
    }

    func testPayoutRowIsReusedWithoutDuplicatingNativeHierarchy() throws {
        let f = ValidatorConfirmationFixture(); let s = f.data.relayInitiated(payout: true); f.data.setup(s.didSetup)
        let model = try XCTUnwrap(retainedFactory(f, .relayInitiated).buildViewModel(viewModelState: s))
        controller.didReceive(confirmationViewModel: model)
        let row = try XCTUnwrap(controller.rootView.payoutAccountView)
        controller.didReceive(confirmationViewModel: model)
        XCTAssertTrue(controller.rootView.payoutAccountView === row)
        XCTAssertEqual(controller.rootView.infoStackView.arrangedSubviews.filter { $0 === row }.count, 1)
    }

    func testPoolHidesPreviousPayoutAndShowsExactPoolName() throws {
        let f = ValidatorConfirmationFixture(); let relay = f.data.relayInitiated(payout: true); f.data.setup(relay.didSetup)
        try controller.didReceive(confirmationViewModel: XCTUnwrap(retainedFactory(f, .relayInitiated).buildViewModel(viewModelState: relay)))
        let pool = f.data.poolInitiated(); f.data.setup(pool.didSetup); pool.didReceive(poolName: "My validators")
        try controller.didReceive(confirmationViewModel: XCTUnwrap(retainedFactory(f, .poolInitiated).buildViewModel(viewModelState: pool)))
        XCTAssertFalse(controller.rootView.poolView.isHidden); XCTAssertEqual(controller.rootView.poolView.valueTop.text, "My validators")
        XCTAssertTrue(controller.rootView.rewardDestinationView.isHidden)
        XCTAssertEqual(controller.rootView.payoutAccountView?.isHidden, true)
    }

    func testHintsReplaceOldViewsAndEmptyHintsRemoveThem() {
        let first = LocalizableResource<[TitleIconViewModel]> { _ in [TitleIconViewModel(title: "First", icon: nil), TitleIconViewModel(title: "Second", icon: nil)] }
        controller.didReceive(hintsViewModel: first)
        let old = controller.rootView.hintViews; XCTAssertEqual(old.count, 2)
        controller.didReceive(hintsViewModel: LocalizableResource { _ in [TitleIconViewModel(title: "Replacement", icon: nil)] })
        XCTAssertTrue(old.allSatisfy { $0.superview == nil }); XCTAssertEqual(controller.rootView.hintViews.count, 1)
        XCTAssertEqual((controller.rootView.hintViews[0] as? IconDetailsView)?.detailsLabel.text, "Replacement")
        controller.didReceive(hintsViewModel: LocalizableResource { _ in [] })
        XCTAssertTrue(controller.rootView.hintViews.isEmpty)
    }

    func testLocaleChangeRefreshesStoredAmountFeeHintsAndTitles() throws {
        let f = ValidatorConfirmationFixture(); let h = try f.ready(.relayInitiated); let factory = retainedFactory(f, .relayInitiated)
        try controller.didReceive(confirmationViewModel: XCTUnwrap(factory.buildViewModel(viewModelState: h.state)))
        controller.didReceive(feeViewModel: factory.buildFeeViewModel(viewModelState: h.state, priceData: nil))
        controller.didReceive(hintsViewModel: LocalizableResource { locale in [TitleIconViewModel(title: locale.identifier, icon: nil)] })
        let oldHint = controller.rootView.hintViews[0]
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de")); controller.applyLocalization()
        XCTAssertTrue(try XCTUnwrap(controller.rootView.amountView.valueTop.text).contains("12,34"))
        XCTAssertEqual(controller.title, R.string.localizable.commonConfirmTitle(preferredLanguages: ["de"]))
        XCTAssertTrue(try XCTUnwrap(controller.rootView.networkFeeFooterView.networkFeeView?.tokenLabel.text).contains("1,25"))
        XCTAssertNil(oldHint.superview)
        XCTAssertTrue(try XCTUnwrap((controller.rootView.hintViews[0] as? IconDetailsView)?.detailsLabel.text).hasPrefix("de"))
    }

    func testNilFeeHidesPriorQuoteAndReplacementRestoresIt() throws {
        let f = ValidatorConfirmationFixture()
        controller.didReceive(feeViewModel: f.balanceFactory.balanceFromPrice(Decimal(125) / 100, priceData: nil, usageCase: .detailsCrypto))
        let fee = try XCTUnwrap(controller.rootView.networkFeeFooterView.networkFeeView)
        XCTAssertTrue(try XCTUnwrap(fee.tokenLabel.text).contains("1.25")); XCTAssertFalse(fee.activityIndicator.isAnimating)
        controller.didReceive(feeViewModel: nil)
        XCTAssertNil(fee.tokenLabel.text); XCTAssertNil(fee.fiatLabel); XCTAssertTrue(fee.activityIndicator.isAnimating)
        controller.didReceive(feeViewModel: f.balanceFactory.balanceFromPrice(Decimal(250) / 100, priceData: nil, usageCase: .detailsCrypto))
        XCTAssertFalse(fee.activityIndicator.isAnimating); XCTAssertTrue(try XCTUnwrap(fee.tokenLabel.text).contains("2.5"))
    }

    func testConfirmationFooterStaysInsideNativeViewport() {
        window.layoutIfNeeded(); let r = controller.rootView
        XCTAssertGreaterThan(r.networkFeeFooterView.actionButton.bounds.width, 0)
        XCTAssertGreaterThan(r.networkFeeFooterView.actionButton.bounds.height, 0)
        XCTAssertLessThanOrEqual(r.contentView.frame.maxY, r.networkFeeFooterView.frame.minY + 1)
        XCTAssertLessThanOrEqual(r.networkFeeFooterView.frame.maxY, r.bounds.height + 1)
    }
}
