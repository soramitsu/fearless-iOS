import UIKit
import XCTest
@testable import fearless

extension ScreenActionLayoutTests {
    func testStakingPayoutActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingPayoutConfirmationViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.networkFeeFooterView.actionButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testStakingBondMoreConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingBMConfirmationViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.networkFeeFooterView.actionButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testCrowdloanConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = CrowdloanContributionConfirmViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.networkFeeFooterView.actionButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testSwapSettingsActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = PolkaswapTransaktionSettingsViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.saveButton,
                title: { R.string.localizable.commonSave(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testSwapConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = PolkaswapSwapConfirmationViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.confirmButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testSuggestedValidatorsActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = SelectValidatorsViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.recommendedValidatorsButton,
                title: { R.string.localizable.stakingPoolSelectValidatorsSuggested(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testClaimCrowdloanActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = ClaimCrowdloanRewardsViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.networkFeeFooterView.actionButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testControllerAccountActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = ControllerAccountViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.actionButton,
                title: { R.string.localizable.commonContinue(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testRewardDestinationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingRewardDestConfirmViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.networkFeeFooterView.actionButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testBondMoreActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingBondMoreViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.networkFeeFooterView.actionButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testBackupCreatePasswordActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = BackupCreatePasswordViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.backupCreatePasswordContinueButton(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testBackupImportedActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = BackupWalletImportedViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.commonContinue(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testBackupPasswordActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = BackupPasswordViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.commonContinue(preferredLanguages: $0.rLanguages) }
            )
        ])
    }
}

extension ScreenActionLayoutTests {
    func testUsernameActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = UsernameSetupViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.nextButton,
                title: { R.string.localizable.commonContinue(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testNodeSelectionActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = NodeSelectionViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.addNodeButton,
                title: { R.string.localizable.addNodeButtonTitle(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testContactCreationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = CreateContactViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.createButton,
                title: { R.string.localizable.contactsCreateContact(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testNetworkIssuesActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = NetworkIssuesNotificationViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.bottomCloseButton,
                title: { R.string.localizable.commonClose(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testWalletNameCreationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = WalletNameViewLayout(mode: .create)
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.commonContinue(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testWalletNameEditingActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = WalletNameViewLayout(mode: .editing(AccountGenerator.generateMetaAccount()))
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.commonSave(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testBackupRisksActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = BackupRiskWarningsViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.backupRisksWarningsContinueButton(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testOnboardingActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = OnboardingViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.nextButton,
                title: { R.string.localizable.commonNext(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testCustomNodeActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = AddCustomNodeViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.addNodeButton,
                title: { R.string.localizable.addNodeButtonTitle(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testConnectionProposalActionsRemainLocalizedAndTouchableOnCompactScreens() throws {
        let view = try WalletConnectProposalViewLayout(status: .proposal(ScreenSessionFixture.proposal()))
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.mainActionButton,
                title: { R.string.localizable.commonApprove(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testActiveConnectionActionsRemainLocalizedAndTouchableOnCompactScreens() throws {
        let view = try WalletConnectProposalViewLayout(status: .active(ScreenSessionFixture.session()))
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.mainActionButton,
                title: { R.string.localizable.commonDisconnect(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testTransactionCompletionActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = AllDoneViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.mainCloseButton,
                title: { R.string.localizable.commonClose(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testAccountStatisticsActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = AccountStatisticsViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.closeButton,
                title: { R.string.localizable.commonClose(preferredLanguages: $0.rLanguages) }
            )
        ])
    }
}
