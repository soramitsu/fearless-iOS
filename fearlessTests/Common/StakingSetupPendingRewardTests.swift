@testable import fearless
import SoraFoundation
import UIKit
import XCTest

final class StakingSetupPendingRewardTests: XCTestCase {
    func testExistingRewardPendingRebindClearsAmountsAndUsesCurrentAccount() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveYourRewardDestination(viewModel: existingReward(name: "Previous", ready: true))
        fixture.controller.didReceiveYourRewardDestination(viewModel: existingReward(name: "Current", ready: false))
        XCTAssertNil(fixture.controller.rewardDestinationView.amountTitle)
        XCTAssertNil(fixture.controller.rewardDestinationView.incomeTitle)
        XCTAssertNil(fixture.controller.rewardDestinationView.priceTitle)
        XCTAssertEqual(fixture.controller.rewardAccountView.subtitle, "Current")
        XCTAssertFalse(fixture.controller.yourRewardDestinationContainer.isHidden)
    }

    func testInitiallyHiddenExistingRewardShowsCurrentAccountWhileEstimateIsPending() throws {
        let fixture = try StakingSetupScreenFixture()
        XCTAssertTrue(fixture.controller.yourRewardDestinationContainer.isHidden)
        fixture.controller.didReceiveYourRewardDestination(viewModel: existingReward(name: "Current", ready: false))
        XCTAssertEqual(fixture.controller.rewardAccountView.subtitle, "Current")
        XCTAssertNil(fixture.controller.rewardDestinationView.amountTitle)
        XCTAssertFalse(fixture.controller.yourRewardDestinationContainer.isHidden)
    }

    func testPendingExistingRewardRecoversToNewValues() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveYourRewardDestination(viewModel: existingReward(name: "Pending", ready: false))
        fixture.controller.didReceiveYourRewardDestination(viewModel: existingReward(name: "Ready", ready: true))
        XCTAssertEqual(fixture.controller.rewardDestinationView.amountTitle, "Ready-amount")
        XCTAssertEqual(fixture.controller.rewardDestinationView.incomeTitle, "2%")
        XCTAssertEqual(fixture.controller.rewardAccountView.subtitle, "Ready")
    }

    func testRepeatedPayoutBindingKeepsOneContainerWidthConstraint() throws {
        let fixture = try StakingSetupScreenFixture()
        for _ in 0 ..< 4 {
            fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true))
        }
        let container = try XCTUnwrap(fixture.stack.arrangedSubviews.last { child in
            fixture.labels(child).contains("account-en")
        })
        let widths = fixture.stack.constraints.filter {
            ($0.firstItem as? UIView) === container && $0.firstAttribute == .width &&
                ($0.secondItem as? UIView) === fixture.stack && $0.secondAttribute == .width
        }
        XCTAssertEqual(widths.count, 1)
    }

    private func existingReward(name: String, ready: Bool) -> LocalizableResource<YourRewardDestinationViewModel> {
        LocalizableResource { _ in
            YourRewardDestinationViewModel(
                accountViewModel: AccountViewModel(title: "Payout", name: name, icon: nil),
                payoutAmount: ready ? name + "-amount" : nil,
                payoutPercentage: ready ? "2%" : nil,
                payoutPrice: ready ? "$2" : nil
            )
        }
    }
}
