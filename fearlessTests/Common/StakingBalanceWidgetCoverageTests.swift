import UIKit
import XCTest
@testable import fearless

final class StakingBalanceWidgetCoverageTests: XCTestCase {
    private typealias Fixture = StakingConfirmationLayoutFixture

    func testBalanceWidgetReplacesRowsAndPreservesOrder() {
        let view = StakingBalanceWidgetView(frame: CGRect(x: 0, y: 0, width: 390, height: 200))
        view.bind(viewModel: StakingBalanceWidgetViewModel(title: "Old", itemViewModels: [
            StakingBalanceWidgetItemViewModel(
                title: "Staked",
                tokenAmountText: "10 DOT",
                usdAmountText: "$25"
            ),
            StakingBalanceWidgetItemViewModel(
                title: "Redeemable",
                tokenAmountText: "2 DOT",
                usdAmountText: nil
            )
        ]))
        view.layoutIfNeeded()
        XCTAssertEqual(Fixture.labels(in: view), ["Old", "Staked", "10 DOT", "$25", "Redeemable", "2 DOT"])
        view.bind(viewModel: StakingBalanceWidgetViewModel(title: "Current", itemViewModels: [
            StakingBalanceWidgetItemViewModel(
                title: "Current stake",
                tokenAmountText: "20 DOT",
                usdAmountText: "$50"
            )
        ]))
        XCTAssertEqual(Fixture.labels(in: view), ["Current", "Current stake", "20 DOT", "$50"])
    }

    func testBalanceWidgetEmptyUpdateRemovesPreviousRows() {
        let view = StakingBalanceWidgetView()
        view.bind(viewModel: StakingBalanceWidgetViewModel(title: "Balance", itemViewModels: [
            StakingBalanceWidgetItemViewModel(title: "Staked", tokenAmountText: "10 DOT", usdAmountText: nil)
        ]))
        view.bind(viewModel: StakingBalanceWidgetViewModel(title: "Unavailable", itemViewModels: []))
        XCTAssertEqual(Fixture.labels(in: view), ["Unavailable"])
    }

    func testUnbondingWidgetTogglesEmptyStateAndReplacesRows() {
        let view = StakingBalanceUnbondingWidgetView()
        view.bind(viewModel: StakingBalanceUnbondingWidgetViewModel(
            title: "Unbonding", emptyListDescription: "No requests", unbondings: []
        ))
        XCTAssertFalse(view.emptyListLabel.isHidden)
        XCTAssertFalse(view.moreButton.isEnabled)
        view.bind(viewModel: StakingBalanceUnbondingWidgetViewModel(
            title: "Unbonding", emptyListDescription: "No requests", unbondings: [Fixture.unbonding(
                "First",
                interval: nil
            )]
        ))
        XCTAssertTrue(view.emptyListLabel.isHidden)
        XCTAssertTrue(view.moreButton.isEnabled)
        view.bind(viewModel: StakingBalanceUnbondingWidgetViewModel(
            title: "Unbonding", emptyListDescription: "No requests", unbondings: [Fixture.unbonding(
                "Second",
                interval: nil
            )]
        ))
        XCTAssertTrue(Fixture.labels(in: view).contains("Second"))
        XCTAssertFalse(Fixture.labels(in: view).contains("First"))
        view.bind(viewModel: StakingBalanceUnbondingWidgetViewModel(
            title: "Done", emptyListDescription: "Completed", unbondings: []
        ))
        XCTAssertFalse(view.emptyListLabel.isHidden)
        XCTAssertEqual(view.emptyListLabel.text, "Completed")
        XCTAssertFalse(view.moreButton.isEnabled)
    }

    func testUnbondingItemRebindsAmountAndSwitchesFromCountdownToCompleted() {
        let view = StakingBalanceUnbondingItemView()
        view.bind(model: Fixture.unbonding("First", interval: 172_800))
        XCTAssertEqual(view.titleLabel.text, "First")
        XCTAssertEqual(view.tokenAmountLabel.text, "10 DOT")
        XCTAssertTrue(view.daysLeftLabel.text?.contains("2") == true)
        view.bind(model: Fixture.unbonding("Second", interval: nil))
        XCTAssertEqual(view.titleLabel.text, "Second")
        XCTAssertEqual(
            view.daysLeftLabel.text,
            R.string.localizable.parachainStakingRequestFinished(preferredLanguages: ["en"])
        )
    }

    func testUnbondingCountdownExpiryDisplaysCompletedState() {
        let view = StakingBalanceUnbondingItemView()
        view.bind(model: Fixture.unbonding("First", interval: 30))
        view.didCountdown(remainedInterval: 1)
        XCTAssertFalse(view.daysLeftLabel.text?.isEmpty ?? true)
        view.didStop(with: 0)
        XCTAssertEqual(
            view.daysLeftLabel.text,
            R.string.localizable.parachainStakingRequestFinished(preferredLanguages: ["en"])
        )
    }

    func testStakeAmountRebindingClearsPreviousIconAndGlow() {
        let view = StakeAmountView()
        view.bind(viewModel: StakeAmountViewModel(
            amountTitle: NSAttributedString(string: "Old"),
            iconViewModel: nil,
            color: "#ff0000"
        ))
        view.iconImageView.image = UIImage()
        view.bind(viewModel: Fixture.amount())
        XCTAssertEqual(view.amountLabel.text, "10 DOT")
        XCTAssertNil(view.iconImageView.image)
        XCTAssertEqual(view.iconBackground.shadowColor, UIColor.clear)
    }
}
