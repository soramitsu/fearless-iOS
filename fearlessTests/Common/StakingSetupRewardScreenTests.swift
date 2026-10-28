@testable import fearless
import SoraFoundation
import UIKit
import XCTest

final class StakingSetupRewardScreenTests: XCTestCase {
    func testRestakeSelectionBindsItsRewardValuesAndHidesAccount() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: false))
        XCTAssertTrue(fixture.restake.isSelected)
        XCTAssertFalse(fixture.payout.isSelected)
        XCTAssertEqual(fixture.restake.amountTitle, "restake-en")
        XCTAssertEqual(fixture.payout.amountTitle, "payout-en")
        XCTAssertFalse(fixture.labels().contains("account-en"))
    }

    func testPayoutSelectionCreatesAccountAndKeepsRewardValues() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true))
        XCTAssertFalse(fixture.restake.isSelected)
        XCTAssertTrue(fixture.payout.isSelected)
        XCTAssertTrue(fixture.labels().contains("account-en"))
        XCTAssertEqual(fixture.payout.incomeTitle, "10%")
    }

    func testSwitchingBackToRestakeRemovesPayoutAccount() throws {
        let fixture = try StakingSetupScreenFixture()
        let count = fixture.stack.arrangedSubviews.count
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true))
        XCTAssertEqual(fixture.stack.arrangedSubviews.count, count + 1)
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: false))
        XCTAssertEqual(fixture.stack.arrangedSubviews.count, count)
        XCTAssertFalse(fixture.labels().contains("account-en"))
    }

    func testRepeatedPayoutBindingKeepsOneAccountContainer() throws {
        let fixture = try StakingSetupScreenFixture()
        let count = fixture.stack.arrangedSubviews.count
        for _ in 0 ..< 3 {
            fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true))
        }
        XCTAssertEqual(fixture.stack.arrangedSubviews.count, count + 1)
        XCTAssertEqual(fixture.labels().filter { $0 == "account-en" }.count, 1)
    }

    func testUnavailableCompoundingHidesRestakeOption() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveRewardDestination(
            viewModel: fixture.destination(payout: true, restakeAvailable: false)
        )
        XCTAssertTrue(fixture.restake.isHidden)
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: false))
        XCTAssertFalse(fixture.restake.isHidden)
    }

    func testDestinationControlsIgnoreReselectingCurrentOption() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: false))
        fixture.restake.sendActions(for: .touchDown)
        fixture.payout.sendActions(for: .touchDown)
        XCTAssertEqual(fixture.presenter.actions, ["setup", "payout"])
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true))
        fixture.payout.sendActions(for: .touchDown)
        fixture.restake.sendActions(for: .touchDown)
        XCTAssertEqual(fixture.presenter.actions, ["setup", "payout", "restake"])
    }

    func testLearnMoreControlForwardsAction() throws {
        let fixture = try StakingSetupScreenFixture()
        let learn: DetailsTriangularedView = try fixture.outlet("learnMoreView")
        learn.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.actions, ["setup", "learn"])
    }

    func testPayoutAccountControlForwardsSelection() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true))
        let container = try XCTUnwrap(fixture.stack.arrangedSubviews.last { child in
            fixture.labels(child).contains("account-en")
        })
        let account = try XCTUnwrap(container.subviews.compactMap { $0 as? DetailsTriangularedView }.first)
        account.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.actions, ["setup", "account"])
    }

    func testLocaleChangeRefreshesDestinationAndAccount() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true))
        fixture.locale.selectedLocalization = "ja"
        fixture.controller.applyLocalization()
        XCTAssertEqual(fixture.payout.amountTitle, "payout-ja")
        XCTAssertTrue(fixture.labels().contains("account-ja"))
        XCTAssertFalse(fixture.labels().contains("account-en"))
    }

    func testNewStateWithoutDestinationDoesNotReviveItOnLocaleChange() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceive(viewModel: fixture.state(
            amount: fixture.amount(2), destination: fixture.destination(payout: true)
        ))
        fixture.controller.didReceive(viewModel: fixture.state(amount: fixture.amount(2)))
        fixture.controller.applyLocalization()
        let choice: UIView = try fixture.outlet("chooseRewardView")
        XCTAssertTrue(choice.isHidden)
        XCTAssertFalse(fixture.labels().contains("account-en"))
    }

    func testPendingRewardEstimateClearsPriorPayoutAmount() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true))
        fixture.controller.didReceiveRewardDestination(viewModel: fixture.destination(payout: true, reward: false))
        XCTAssertNotEqual(fixture.payout.amountTitle, "payout-en")
        XCTAssertNotEqual(fixture.restake.amountTitle, "restake-en")
    }

    func testExistingRewardDestinationLocalizesOnLanguageChange() throws {
        let fixture = try StakingSetupScreenFixture()
        fixture.controller.didReceiveYourRewardDestination(viewModel: LocalizableResource { locale in
            YourRewardDestinationViewModel(
                accountViewModel: AccountViewModel(
                    title: "title-\(locale.identifier)", name: "name-\(locale.identifier)", icon: nil
                ),
                payoutAmount: "amount-\(locale.identifier)", payoutPercentage: "2%", payoutPrice: "$2"
            )
        })
        fixture.locale.selectedLocalization = "ja"
        fixture.controller.applyLocalization()
        XCTAssertEqual(fixture.controller.rewardDestinationView.amountTitle, "amount-ja")
        XCTAssertEqual(fixture.controller.rewardAccountView.subtitle, "name-ja")
    }
}
