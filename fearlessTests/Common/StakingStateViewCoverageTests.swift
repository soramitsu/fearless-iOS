import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class StakingStateViewCoverageTests: XCTestCase {
    func testWaitingAtNormalEraShowsCountdownThenClearsWhenUnavailable() {
        let view = NominatorStateView()
        let countdown = EraCountdown(
            activeEra: 3,
            currentEra: 3,
            eraLength: 6,
            sessionLength: 10,
            activeEraStartSessionIndex: 18,
            currentSessionIndex: 20,
            currentSlot: 205,
            genesisSlot: 0,
            blockCreationTime: 6000,
            createdAtDate: Date()
        )
        view.bind(viewModel: nomination(.waiting(eraCountdown: countdown, nominationEra: 3)))
        XCTAssertFalse(view.statusView.valueView.detailsLabel.text?.isEmpty ?? true)
        view.bind(viewModel: nomination(.waiting(eraCountdown: nil, nominationEra: 3)))
        XCTAssertEqual(view.statusView.valueView.detailsLabel.text, "")
    }

    func testWaitingAtMaximumEraDoesNotOverflowAndClearsStaleCountdown() {
        let view = NominatorStateView()
        let countdown = EraCountdown(
            activeEra: 3,
            currentEra: 3,
            eraLength: 6,
            sessionLength: 10,
            activeEraStartSessionIndex: 18,
            currentSessionIndex: 20,
            currentSlot: 205,
            genesisSlot: 0,
            blockCreationTime: 6000,
            createdAtDate: Date()
        )
        view.bind(viewModel: nomination(.active(era: 5)))
        view.bind(viewModel: nomination(.waiting(eraCountdown: countdown, nominationEra: UInt32.max)))
        XCTAssertEqual(view.statusView.valueView.detailsLabel.text, "")
        XCTAssertFalse(view.statusView.isHidden)
    }

    func testNominatorStatusesUseMatchingLabelsAndEraAcrossLocales() {
        for locale in [Locale(identifier: "en"), Locale(identifier: "ja")] {
            let view = NominatorStateView()
            view.locale = locale
            view.bind(viewModel: nomination(.active(era: 5)))
            XCTAssertEqual(
                view.statusView.titleView.titleLabel.text,
                R.string.localizable.stakingNominatorStatusActive(preferredLanguages: locale.rLanguages)
                    .uppercased()
            )
            XCTAssertEqual(
                view.statusView.valueView.detailsLabel.text,
                R.string.localizable.stakingEraTitle("5", preferredLanguages: locale.rLanguages).uppercased()
            )
            view.bind(viewModel: nomination(.inactive(era: 6)))
            XCTAssertEqual(
                view.statusView.titleView.titleLabel.text,
                R.string.localizable.stakingNominatorStatusInactive(preferredLanguages: locale.rLanguages)
                    .uppercased()
            )
            XCTAssertFalse(view.statusView.isHidden)
            XCTAssertTrue(view.statusButton.isUserInteractionEnabled)
        }
    }

    func testUnsetValidatorsClearPreviousEraDetails() {
        let view = NominatorStateView()
        view.bind(viewModel: nomination(.active(era: 5)))
        view.bind(viewModel: nomination(.validatorsNotSelected))
        XCTAssertEqual(view.statusView.valueView.detailsLabel.text, "")
        XCTAssertTrue(view.statusButton.isUserInteractionEnabled)
    }

    func testWaitingWithoutCountdownClearsPreviousStatusDetails() {
        let view = NominatorStateView()
        view.bind(viewModel: nomination(.active(era: 5)))
        view.bind(viewModel: nomination(.waiting(eraCountdown: nil, nominationEra: 5)))
        XCTAssertEqual(view.statusView.valueView.detailsLabel.text, "")
        XCTAssertFalse(view.statusView.isHidden)
    }

    func testUndefinedNominatorStatusDisablesItsAction() {
        let view = NominatorStateView()
        view.bind(viewModel: nomination(.undefined))
        XCTAssertTrue(view.statusView.isHidden)
        XCTAssertFalse(view.statusButton.isUserInteractionEnabled)
        view.didAppearSkeleton()
        view.didUpdateSkeletonLayout()
        view.didDisappearSkeleton()
    }

    func testRedeemableAndUnstakingRowsAppearAndClearIndependently() {
        let view = NominatorStateView()
        let redeemable = StakingUnitInfoViewModel(value: "3 DOT", subtitle: "$9")
        let unstaking = StakingUnitInfoViewModel(value: "4 DOT", subtitle: "$12")
        view.bind(viewModel: nomination(.active(era: 5), redeemable: redeemable, unstaking: unstaking))
        XCTAssertEqual(view.redeemableView.valueLabel.text, "3 DOT")
        XCTAssertEqual(view.unstakingView.subtitleLabel.text, "$12")
        XCTAssertFalse(view.redeemableView.isHidden)
        XCTAssertFalse(view.unstakingView.isHidden)
        view.bind(viewModel: nomination(.active(era: 5), redeemable: nil, unstaking: unstaking))
        XCTAssertTrue(view.redeemableView.isHidden)
        XCTAssertNil(view.redeemableView.valueLabel.text)
        XCTAssertFalse(view.unstakingView.isHidden)
    }

    func testNominatorLocaleChangeReevaluatesAmountsAndRewardTitle() {
        let view = NominatorStateView()
        view.locale = Locale(identifier: "en")
        view.bind(viewModel: nomination(.active(era: 5)))
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.stakeAmountView.valueLabel.text, "stake-ja")
        XCTAssertEqual(view.rewardTitleLabel.text, "rewards-ja")
    }

    func testValidatorStatusesUpdateLabelAndInteraction() {
        let view = ValidatorStateView()
        view.locale = Locale(identifier: "en")
        view.bind(viewModel: validation(.active(era: 3)))
        XCTAssertEqual(
            view.statusView.titleView.titleLabel.text,
            R.string.localizable.stakingNominatorStatusActive(preferredLanguages: ["en"]).uppercased()
        )
        view.bind(viewModel: validation(.inactive(era: 4)))
        XCTAssertEqual(
            view.statusView.titleView.titleLabel.text,
            R.string.localizable.stakingNominatorStatusInactive(preferredLanguages: ["en"]).uppercased()
        )
        view.bind(viewModel: validation(.undefined))
        XCTAssertTrue(view.statusView.isHidden)
        XCTAssertFalse(view.statusButton.isUserInteractionEnabled)
    }

    func testValidatorLocaleChangeReevaluatesAmounts() {
        let view = ValidatorStateView()
        view.bind(viewModel: validation(.active(era: 3)))
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.stakeAmountView.valueLabel.text, "stake-ja")
        XCTAssertEqual(view.rewardAmountView.valueLabel.text, "reward-ja")
    }

    func testStateActionsReachDelegateOnce() {
        let view = StakingStateView()
        let delegate = StateViewDelegateSpy()
        view.delegate = delegate
        view.moreButton.sendActions(for: .touchUpInside)
        view.statusButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(delegate.actions, ["more", "status"])
    }

    func testSkeletonOptionsRecoverToVisibleValuesAfterDataArrives() {
        let view = ValidatorStateView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 220)
        view.layoutIfNeeded()
        view.setupSkeleton(options: [.stake, .rewards, .status, .price])
        view.didAppearSkeleton()
        view.didUpdateSkeletonLayout()
        view.didDisappearSkeleton()
        view.bind(viewModel: validation(.active(era: 3)))
        XCTAssertEqual(view.stakeAmountView.alpha, 1)
        XCTAssertEqual(view.rewardAmountView.alpha, 1)
        XCTAssertFalse(view.statusView.isHidden)
    }
}

private extension StakingStateViewCoverageTests {
    func nomination(
        _ status: NominationViewStatus,
        redeemable: StakingUnitInfoViewModel? = nil,
        unstaking: StakingUnitInfoViewModel? = nil
    )
        -> LocalizableResource<NominationViewModelProtocol> {
        LocalizableResource { locale in
            NominationViewModel(
                totalStakedAmount: "stake-\(locale.identifier)",
                totalStakedPrice: "$30",
                totalRewardAmount: "reward-\(locale.identifier)",
                totalRewardPrice: "$3",
                status: status,
                hasPrice: true,
                redeemableViewModel: redeemable,
                unstakingViewModel: unstaking,
                rewardViewTitle: "rewards-\(locale.identifier)"
            )
        }
    }

    func validation(_ status: ValidationViewStatus) -> LocalizableResource<ValidationViewModelProtocol> {
        LocalizableResource { locale in
            ValidationViewModel(
                totalStakedAmount: "stake-\(locale.identifier)",
                totalStakedPrice: "$30",
                totalRewardAmount: "reward-\(locale.identifier)",
                totalRewardPrice: "$3",
                status: status,
                hasPrice: true
            )
        }
    }
}

private final class StateViewDelegateSpy: StakingStateViewDelegate {
    var actions: [String] = []
    func stakingStateViewDidReceiveMoreAction(_: StakingStateView) {
        actions.append("more")
    }

    func stakingStateViewDidReceiveStatusAction(_: StakingStateView) {
        actions.append("status")
    }
}
