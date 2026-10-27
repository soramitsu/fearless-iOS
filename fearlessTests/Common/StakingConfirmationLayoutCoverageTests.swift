import UIKit
import XCTest
@testable import fearless

final class StakingConfirmationLayoutCoverageTests: XCTestCase {
    private typealias Fixture = StakingConfirmationLayoutFixture

    func testUnbondConfirmationBindsAccountCollatorAmountAndHints() {
        let view = StakingUnbondConfirmLayout(frame: CGRect(x: 0, y: 0, width: 320, height: 568))
        view.locale = Locale(identifier: "en")
        view.bind(confirmationViewModel: Fixture.unbond())
        view.layoutIfNeeded()
        XCTAssertEqual(view.accountView.valueTop.text, "Alice")
        XCTAssertEqual(view.accountView.valueBottom.text, "new-address")
        XCTAssertEqual(view.collatorView.valueTop.text, "Validator")
        XCTAssertFalse(view.collatorView.isHidden)
        XCTAssertEqual(view.amountView.valueTop.text, "amount-en")
        XCTAssertEqual(view.stakeAmountView.amountLabel.text, "10 DOT")
        XCTAssertEqual(view.hintViews.count, 2)
        XCTAssertGreaterThan(view.infoBackground.frame.height, 0)
    }

    func testUnbondRebindingClearsMissingSenderNameAndCollator() {
        let view = StakingUnbondConfirmLayout()
        view.bind(confirmationViewModel: Fixture.unbond())
        view.bind(confirmationViewModel: Fixture.unbond(name: nil, collator: nil))
        XCTAssertNil(view.accountView.valueTop.text)
        XCTAssertEqual(view.accountView.valueBottom.text, "new-address")
        XCTAssertTrue(view.collatorView.isHidden)
    }

    func testUnbondRebindingCannotDisplayAnUnavailableStakeAmount() {
        let view = StakingUnbondConfirmLayout()
        view.bind(confirmationViewModel: Fixture.unbond())
        view.bind(confirmationViewModel: Fixture.unbond(stake: false))
        XCTAssertTrue(view.stakeAmountView.isHidden || view.stakeAmountView.amountLabel.text?
            .isEmpty != false)
    }

    func testUnbondHintsReplaceInOrderAndClearWithoutDuplicates() {
        let view = StakingUnbondConfirmLayout()
        view.locale = Locale(identifier: "en")
        view.bind(confirmationViewModel: Fixture.unbond())
        let previous = view.hintViews
        view.bind(confirmationViewModel: Fixture.unbond(hints: ["Replacement"]))
        XCTAssertTrue(previous.allSatisfy { $0.superview == nil })
        XCTAssertEqual(view.hintViews.flatMap { Fixture.labels(in: $0) }, ["Replacement-en"])
        view.bind(confirmationViewModel: Fixture.unbond(hints: []))
        XCTAssertTrue(view.hintViews.isEmpty)
    }

    func testUnbondLocaleChangeRebindsLocalizedAmountsAndHints() {
        let view = StakingUnbondConfirmLayout()
        view.locale = Locale(identifier: "en")
        view.bind(confirmationViewModel: Fixture.unbond())
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.amountView.valueTop.text, "amount-ja")
        XCTAssertEqual(view.hintViews.flatMap { Fixture.labels(in: $0) }, ["First-ja", "Second-ja"])
        XCTAssertEqual(view.networkFeeFooterView.locale.identifier, "ja")
    }

    func testRedeemConfirmationBindsAccountAmountAndCollator() {
        let view = StakingRedeemConfirmationLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.locale = Locale(identifier: "en")
        view.bind(confirmationViewModel: Fixture.redeem())
        view.layoutIfNeeded()
        XCTAssertEqual(view.accountView.valueTop.text, "Alice")
        XCTAssertEqual(view.accountView.valueBottom.text, "new-address")
        XCTAssertEqual(view.collatorView.valueTop.text, "Validator")
        XCTAssertEqual(view.amountView.valueTop.text, "amount-en")
        XCTAssertEqual(view.stakeAmountView.amountLabel.text, "10 DOT")
        XCTAssertGreaterThan(view.infoBackground.frame.height, 0)
    }

    func testRedeemRebindingClearsMissingSenderNameAndCollator() {
        let view = StakingRedeemConfirmationLayout()
        view.bind(confirmationViewModel: Fixture.redeem())
        view.bind(confirmationViewModel: Fixture.redeem(name: nil, collator: nil))
        XCTAssertNil(view.accountView.valueTop.text)
        XCTAssertTrue(view.collatorView.isHidden)
    }

    func testRedeemRebindingCannotDisplayAnUnavailableStakeAmount() {
        let view = StakingRedeemConfirmationLayout()
        view.bind(confirmationViewModel: Fixture.redeem())
        view.bind(confirmationViewModel: Fixture.redeem(stake: false))
        XCTAssertTrue(view.stakeAmountView.isHidden || view.stakeAmountView.amountLabel.text?
            .isEmpty != false)
    }

    func testRedeemHintsReplaceAndClearWithoutLeakingOldRows() {
        let view = StakingRedeemConfirmationLayout()
        view.bind(hintViewModels: [TitleIconViewModel(title: "Old", icon: nil)])
        let previous = view.hintViews
        view.bind(hintViewModels: [TitleIconViewModel(title: "New", icon: nil)])
        XCTAssertTrue(previous.allSatisfy { $0.superview == nil })
        XCTAssertEqual(view.hintViews.flatMap { Fixture.labels(in: $0) }, ["New"])
        view.bind(hintViewModels: [])
        XCTAssertTrue(view.hintViews.isEmpty)
    }

    func testRedeemLocaleChangeRebindsItsLocalizedAmount() {
        let view = StakingRedeemConfirmationLayout()
        view.locale = Locale(identifier: "en")
        view.bind(confirmationViewModel: Fixture.redeem())
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.amountView.valueTop.text, "amount-ja")
        XCTAssertEqual(view.networkFeeFooterView.locale.identifier, "ja")
    }

    func testRebondFallsBackToAddressAndClearsThePreviousIcon() {
        let view = StakingRebondConfirmationLayout()
        view.bind(confirmationViewModel: Fixture.rebond())
        XCTAssertEqual(view.accountView.subtitle, "Alice")
        view.accountView.iconImage = UIImage()
        view.bind(confirmationViewModel: Fixture.rebond(name: nil))
        XCTAssertEqual(view.accountView.subtitle, "new-address")
        XCTAssertEqual(view.accountView.subtitleLabel?.lineBreakMode, .byTruncatingMiddle)
        XCTAssertNil(view.accountView.iconImage)
        XCTAssertFalse(view.amountView.isUserInteractionEnabled)
    }

    func testRebondLocaleChangeRebindsItsLocalizedAmount() {
        let view = StakingRebondConfirmationLayout()
        view.locale = Locale(identifier: "en")
        view.bind(confirmationViewModel: Fixture.rebond())
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.amountView.inputFieldText, "amount-ja")
        XCTAssertEqual(view.amountView.locale.identifier, "ja")
    }

    func testUnbondAndRedeemFeeAndFiatBindingsCanBeCleared() {
        let unbond = StakingUnbondConfirmLayout()
        let redeem = StakingRedeemConfirmationLayout()
        for bind in [unbond.bind(feeViewModel:), redeem.bind(feeViewModel:)] {
            bind(BalanceViewModel(amount: "2 DOT", price: "$5"))
        }
        XCTAssertEqual(unbond.feeView.valueTop.text, "2 DOT")
        XCTAssertEqual(redeem.feeView.valueBottom.text, "$5")
        unbond.bind(feeViewModel: nil)
        redeem.bind(feeViewModel: nil)
        XCTAssertEqual(unbond.feeView.valueTop.alpha, 0)
        XCTAssertEqual(redeem.feeView.valueBottom.alpha, 0)
        unbond.bind(assetViewModel: Fixture.asset())
        redeem.bind(assetViewModel: Fixture.asset())
        XCTAssertEqual(unbond.amountView.valueBottom.text, "$25")
        unbond.bind(assetViewModel: Fixture.asset(price: nil))
        redeem.bind(assetViewModel: Fixture.asset(price: nil))
        XCTAssertNil(unbond.amountView.valueBottom.text)
        XCTAssertNil(redeem.amountView.valueBottom.text)
    }
}
