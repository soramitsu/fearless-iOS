import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class StakingPoolManagementTests: XCTestCase {
    func testPoolBalancesAndTotalKeepIndependentValues() {
        let view = StakingPoolManagementViewLayout()
        view.bind(poolName: "Pool 7")
        view.bind(balanceViewModel: BalanceViewModel(amount: "10 DOT", price: "$50"))
        view.bind(unstakeBalanceViewModel: BalanceViewModel(amount: "2 DOT", price: "$10"))
        view.bind(stakedAmountString: NSAttributedString(string: "8 DOT"))
        XCTAssertEqual(view.poolInfoView.valueLabel.text, "Pool 7")
        XCTAssertEqual(view.balanceView.valueTop.text, "10 DOT")
        XCTAssertEqual(view.balanceView.valueBottom.text, "$50")
        XCTAssertEqual(view.unstakingView.valueTop.text, "2 DOT")
        XCTAssertEqual(view.unstakingView.valueBottom.text, "$10")
        XCTAssertEqual(view.totalStakeLabel.attributedText?.string, "8 DOT")
    }

    func testClaimRedeemAndValidatorAlertsToggleIndependentlyAndClearValues() {
        let view = StakingPoolManagementViewLayout()
        let balance = BalanceViewModel(amount: "2 DOT", price: "$10")
        view.bind(claimableViewModel: balance)
        view.bind(redeemableViewModel: balance)
        view.setSelectValidatorsAlert(visible: true)
        XCTAssertFalse(view.claimView.isHidden)
        XCTAssertFalse(view.redeemView.isHidden)
        XCTAssertFalse(view.selectValidatorsView.isHidden)
        XCTAssertEqual(view.claimView.subtitle, "2 DOT")
        XCTAssertEqual(view.redeemView.subtitle, "2 DOT")
        view.bind(claimableViewModel: nil)
        XCTAssertTrue(view.claimView.isHidden)
        XCTAssertFalse(view.redeemView.isHidden)
        view.bind(redeemableViewModel: nil)
        view.setSelectValidatorsAlert(visible: false)
        XCTAssertTrue(view.redeemView.isHidden)
        XCTAssertTrue(view.selectValidatorsView.isHidden)
        XCTAssertNil(view.claimView.subtitle)
        XCTAssertNil(view.redeemView.subtitle)
    }

    func testStakeAndUnstakeAvailabilitySupportsAllStateCombinations() {
        let view = StakingPoolManagementViewLayout()
        for stake in [false, true] {
            for unstake in [false, true] {
                view.bind(viewModel: StakingPoolManagementViewModel(
                    stakeMoreButtonVisible: stake,
                    unstakeButtonVisible: unstake
                ))
                XCTAssertEqual(view.stakeMoreButton.isHidden, !stake)
                XCTAssertEqual(view.unstakeButton.isHidden, !unstake)
            }
        }
    }

    func testRedeemDelayReevaluatesItsResourceWhenLocaleChanges() {
        let view = StakingPoolManagementViewLayout()
        view.locale = Locale(identifier: "en")
        view.bind(redeemDelayViewModel: LocalizableResource { $0.identifier == "ja" ? "28日" : "28 days" })
        XCTAssertEqual(view.reedeemDelayView.valueLabel.text, "28 days")
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.reedeemDelayView.valueLabel.text, "28日")
        view.locale = Locale(identifier: "en")
        XCTAssertEqual(view.reedeemDelayView.valueLabel.text, "28 days")
    }

    func testMissingRedeemDelayHidesRowAndCannotReappearAfterLocaleChange() {
        let view = StakingPoolManagementViewLayout()
        view.bind(redeemDelayViewModel: LocalizableResource { _ in "28 days" })
        XCTAssertFalse(view.reedeemDelayView.isHidden)
        view.bind(redeemDelayViewModel: nil)
        XCTAssertTrue(view.reedeemDelayView.isHidden)
        view.locale = Locale(identifier: "ja")
        XCTAssertTrue(view.reedeemDelayView.isHidden)
    }
}
