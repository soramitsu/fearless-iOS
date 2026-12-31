import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class RewardDestinationScreenCoverageTests: XCTestCase {
    func testSetupRunsOnceAndLoadsBothRewardOptions() throws {
        let (view, presenter) = try makeView()
        view.loadViewIfNeeded()
        XCTAssertEqual(presenter.actions, ["setup"])
        XCTAssertEqual(view.rootView.restakeOptionView.amountLabel.alpha, 0)
        XCTAssertEqual(view.rootView.payoutOptionView.amountLabel.alpha, 0)
    }

    func testSynchronousSetupResultIsNotCoveredByLoadingSkeleton() throws {
        let presenter = RewardDestinationPresenterSpy()
        let locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        let view = StakingRewardDestSetupViewController(presenter: presenter, localizationManager: locale)
        let resource = model()
        presenter.onSetup = { [weak view] in view?.didReceiveRewardDestination(viewModel: resource) }
        view.loadViewIfNeeded()
        XCTAssertEqual(view.rootView.payoutOptionView.amountLabel.alpha, 1)
        XCTAssertEqual(view.rootView.payoutOptionView.amountTitle, "payout-en")
        XCTAssertTrue(view.rootView.actionButton.isEnabled)
    }

    func testContinueStartsDisabledBeforeAnyDestinationIsKnown() throws {
        let (view, _) = try makeView()
        XCTAssertFalse(view.rootView.actionButton.isEnabled)
    }

    func testRestakeBindingHidesPayoutAccountAndShowsBothEstimates() throws {
        let (view, _) = try makeView()
        view.didReceiveRewardDestination(viewModel: model())
        XCTAssertTrue(view.rootView.restakeOptionView.isSelected)
        XCTAssertFalse(view.rootView.payoutOptionView.isSelected)
        XCTAssertTrue(view.rootView.accountView.isHidden)
        XCTAssertEqual(view.rootView.restakeOptionView.amountTitle, "restake-en")
        XCTAssertEqual(view.rootView.payoutOptionView.amountTitle, "payout-en")
        XCTAssertEqual(view.rootView.restakeOptionView.amountLabel.alpha, 1)
        XCTAssertEqual(view.rootView.payoutOptionView.amountLabel.alpha, 1)
        XCTAssertTrue(view.rootView.actionButton.isEnabled)
    }

    func testPayoutBindingShowsAccountAndDisablesUnsupportedRestake() throws {
        let (view, _) = try makeView()
        view.didReceiveRewardDestination(viewModel: model(payout: true, restakeAvailable: false))
        XCTAssertTrue(view.rootView.payoutOptionView.isSelected)
        XCTAssertFalse(view.rootView.restakeOptionView.isSelected)
        XCTAssertTrue(view.rootView.restakeOptionView.isHidden)
        XCTAssertFalse(view.rootView.accountView.isHidden)
        XCTAssertEqual(view.rootView.accountView.subtitle, "account-en")
    }

    func testSwitchingDestinationClearsOppositeSelection() throws {
        let (view, _) = try makeView()
        for payout in [true, false, true, false] {
            view.didReceiveRewardDestination(viewModel: model(payout: payout))
            XCTAssertEqual(view.rootView.payoutOptionView.isSelected, payout)
            XCTAssertEqual(view.rootView.restakeOptionView.isSelected, !payout)
            XCTAssertEqual(view.rootView.accountView.isHidden, !payout)
        }
    }

    func testCanApplyDisablesContinueWhenNoChangeIsPending() throws {
        let (view, _) = try makeView()
        view.didReceiveRewardDestination(viewModel: model(canApply: false))
        XCTAssertFalse(view.rootView.actionButton.isEnabled)
        view.didReceiveRewardDestination(viewModel: model(canApply: true))
        XCTAssertTrue(view.rootView.actionButton.isEnabled)
        view.didReceiveRewardDestination(viewModel: nil)
        XCTAssertFalse(view.rootView.actionButton.isEnabled)
    }

    func testTappingCurrentSelectionDoesNotSendDuplicateRequest() throws {
        let (view, presenter) = try makeView()
        view.didReceiveRewardDestination(viewModel: model())
        view.rootView.restakeOptionView.sendActions(for: .touchUpInside)
        view.rootView.payoutOptionView.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.actions, ["setup", "payout"])
        view.didReceiveRewardDestination(viewModel: model(payout: true))
        view.rootView.payoutOptionView.sendActions(for: .touchUpInside)
        view.rootView.restakeOptionView.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.actions, ["setup", "payout", "restake"])
    }

    func testLearnMoreAccountAndProceedActionsRouteExactlyOnce() throws {
        let (view, presenter) = try makeView()
        view.didReceiveRewardDestination(viewModel: model(payout: true))
        view.rootView.learnMoreView.sendActions(for: .touchUpInside)
        view.rootView.accountView.sendActions(for: .touchUpInside)
        view.rootView.actionButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(presenter.actions, ["setup", "learn", "account", "proceed"])
    }

    func testRewardAmountsRefreshAfterLocaleChanges() throws {
        let (view, _) = try makeView()
        view.didReceiveRewardDestination(viewModel: model(payout: true))
        view.localizationManager?.selectedLocalization = "ja"
        view.applyLocalization()
        XCTAssertEqual(view.rootView.restakeOptionView.amountTitle, "restake-ja")
        XCTAssertEqual(view.rootView.payoutOptionView.amountTitle, "payout-ja")
        XCTAssertEqual(view.rootView.accountView.subtitle, "account-ja")
    }

    func testFeeRefreshesAfterLocaleChanges() throws {
        let (view, _) = try makeView()
        view.didReceiveFee(viewModel: LocalizableResource { locale in
            BalanceViewModel(amount: "fee-\(locale.identifier)", price: "$0.01")
        })
        view.localizationManager?.selectedLocalization = "ja"
        view.applyLocalization()
        XCTAssertTrue(labels(view.view).contains("fee-ja"))
        XCTAssertFalse(labels(view.view).contains("fee-en"))
    }

    func testLoadingNewEstimateHidesPreviousRewardAmounts() throws {
        let (view, _) = try makeView()
        view.didReceiveRewardDestination(viewModel: model())
        view.didReceiveRewardDestination(viewModel: model(hasRewards: false))
        XCTAssertEqual(view.rootView.payoutOptionView.amountLabel.alpha, 0)
        XCTAssertEqual(view.rootView.restakeOptionView.amountLabel.alpha, 0)
        view.didReceiveRewardDestination(viewModel: model())
        XCTAssertEqual(view.rootView.payoutOptionView.amountLabel.alpha, 1)
        XCTAssertEqual(view.rootView.payoutOptionView.amountTitle, "payout-en")
    }

    func testResetToUnknownDestinationHidesPreviouslySelectedAccount() throws {
        let (view, _) = try makeView()
        view.didReceiveRewardDestination(viewModel: model(payout: true))
        view.didReceiveRewardDestination(viewModel: nil)
        XCTAssertTrue(view.rootView.accountView.isHidden)
        XCTAssertEqual(view.rootView.payoutOptionView.amountLabel.alpha, 0)
        XCTAssertFalse(view.rootView.actionButton.isEnabled)
    }

    func testRepeatedLayoutAndLoadingRecoveryPreserveVisibleAmounts() throws {
        let (view, _) = try makeView()
        view.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        view.view.layoutIfNeeded()
        view.viewWillLayoutSubviews()
        view.didReceiveRewardDestination(viewModel: model())
        for width: CGFloat in [320, 430, 390] {
            view.view.frame.size.width = width
            view.view.setNeedsLayout()
            view.view.layoutIfNeeded()
            view.viewWillLayoutSubviews()
            XCTAssertEqual(view.rootView.payoutOptionView.amountLabel.alpha, 1)
            XCTAssertEqual(view.rootView.payoutOptionView.amountTitle, "payout-en")
        }
    }

    private func makeView() throws
        -> (StakingRewardDestSetupViewController, RewardDestinationPresenterSpy) {
        let presenter = RewardDestinationPresenterSpy()
        let locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        let view = StakingRewardDestSetupViewController(presenter: presenter, localizationManager: locale)
        view.loadViewIfNeeded()
        return (view, presenter)
    }

    private func model(
        payout: Bool = false,
        canApply: Bool = true,
        restakeAvailable: Bool = true,
        hasRewards: Bool = true
    ) -> ChangeRewardDestinationViewModel {
        ChangeRewardDestinationViewModel(selectionViewModel: LocalizableResource { locale in
            RewardDestinationViewModel(rewardViewModel: hasRewards ? DestinationReturnViewModel(
                restakeAmount: "restake-\(locale.identifier)", restakePercentage: "10%", restakePrice: "$10",
                payoutAmount: "payout-\(locale.identifier)", payoutPercentage: "8%", payoutPrice: "$8",
                restakeAvailable: restakeAvailable
            ) : nil, type: payout ? .payout(
                icon: nil,
                title: "account-\(locale.identifier)",
                address: "address"
            ) : .restake)
        }, canApply: canApply)
    }

    private func labels(_ view: UIView) -> [String] {
        view.subviews.flatMap { (($0 as? UILabel)?.text).map { [$0] } ?? labels($0) }
    }
}

private final class RewardDestinationPresenterSpy: StakingRewardDestSetupPresenterProtocol {
    var actions: [String] = []
    var onSetup: (() -> Void)?
    func setup() {
        actions.append("setup")
        onSetup?()
    }

    func selectRestakeDestination() {
        actions.append("restake")
    }

    func selectPayoutDestination() {
        actions.append("payout")
    }

    func selectPayoutAccount() {
        actions.append("account")
    }

    func displayLearnMore() {
        actions.append("learn")
    }

    func proceed() {
        actions.append("proceed")
    }
}
