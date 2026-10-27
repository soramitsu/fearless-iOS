import SSFModels
import XCTest
@testable import fearless

final class StakingMainPresenterActionTests: XCTestCase {
    func testMainActionPassesCurrentEstimateAndWallet() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.didReceive(stashItem: nil)
        fixture.presenter.updateAmount(7)
        fixture.presenter.performMainAction()
        XCTAssertEqual(fixture.router.routes.last?.kind, "setup")
        XCTAssertEqual(fixture.router.routes.last?.wallet.metaId, fixture.wallet.metaId)
        XCTAssertEqual(fixture.router.amounts.last.flatMap { $0 }, 7)
    }

    func testMissingAssetDoesNotNavigateToStakingTransactions() {
        let fixture = StakingPresenterFixture()
        fixture.presenter.performMainAction()
        fixture.presenter.performBondMoreAction()
        fixture.presenter.performRedeemAction()
        fixture.presenter.performChangeValidatorsAction()
        fixture.presenter.performAnalyticsAction()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testBondMoreAndValidatorChangesUseSelectedChain() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.performBondMoreAction()
        fixture.presenter.performChangeValidatorsAction()
        XCTAssertEqual(fixture.router.routes.map(\.kind), ["bondMore", "validators"])
        XCTAssertTrue(fixture.router.routes.allSatisfy { $0.asset == fixture.asset })
        XCTAssertTrue(fixture.router.routes.allSatisfy { $0.wallet.metaId == fixture.wallet.metaId })
    }

    func testWalletUpdateChangesActionContextEvenBeforeGlobalSettingsRefresh() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        let next = AccountGenerator.generateMetaAccount()
        fixture.presenter.didReceive(selectedWallet: next)
        fixture.presenter.performBondMoreAction()
        XCTAssertEqual(fixture.router.routes.last?.wallet.metaId, next.metaId)
    }

    func testGlobalWalletChangeCannotSilentlyRelabelStillDisplayedAccount() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        SelectedWalletSettings.shared.internalValue = AccountGenerator.generateMetaAccount()
        fixture.presenter.performBondMoreAction()
        XCTAssertEqual(fixture.router.routes.last?.wallet.metaId, fixture.wallet.metaId)
    }

    func testBondedManagementOffersOnlyApplicableActions() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        try fixture.bond()
        fixture.presenter.performManageStakingAction()
        XCTAssertEqual(fixture.router.managedItems.map(kind), ["balance", "setup", "destination", "controller"])
        XCTAssertEqual((fixture.router.managedContext as? [StakingManageOption])?.count, 4)
    }

    func testNominatorManagementCountsUniqueTargets() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        try fixture.bond(role: "nominator")
        fixture.presenter.performManageStakingAction()
        XCTAssertEqual(fixture.router.managedItems.map(kind), ["balance", "destination", "validators", "controller"])
        guard case let .changeValidators(count) = fixture.router.managedItems[2]
        else { return XCTFail("Missing validator action") }
        XCTAssertEqual(count, 2)
    }

    func testValidatorManagementContainsValidatorDetails() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        try fixture.bond(role: "validator")
        fixture.presenter.performManageStakingAction()
        XCTAssertEqual(fixture.router.managedItems.map(kind), ["balance", "destination", "validator", "controller"])
    }

    func testPickerRejectsInvalidIndicesAndContext() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.modalPickerDidSelectModelAtIndex(-1, context: [StakingManageOption.stakingBalance] as NSArray)
        fixture.presenter.modalPickerDidSelectModelAtIndex(1, context: [StakingManageOption.stakingBalance] as NSArray)
        fixture.presenter.modalPickerDidSelectModelAtIndex(0, context: "wrong" as NSString)
        fixture.presenter.modalPickerDidSelectModelAtIndex(0, context: nil)
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testPickerRoutesEachDirectManagementActionWithCurrentWalletAndAsset() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        let cases: [(StakingManageOption, String)] = [
            (.stakingBalance, "balance"), (.rewardDestination, "rewardDestination"),
            (.changeValidators(count: 1), "validators"), (.controllerAccount, "controller")
        ]
        for (option, expected) in cases {
            fixture.presenter.modalPickerDidSelectModelAtIndex(0, context: [option] as NSArray)
            XCTAssertEqual(fixture.router.routes.last?.kind, expected)
            XCTAssertEqual(fixture.router.routes.last?.asset, fixture.asset)
            XCTAssertEqual(fixture.router.routes.last?.wallet.metaId, fixture.wallet.metaId)
        }
    }

    func testPayoutPickerChoosesValidatorOrNominatorDestination() throws {
        for role in ["bonded", "nominator", "validator"] {
            let fixture = StakingPresenterFixture()
            fixture.select()
            try fixture.bond(role: role)
            fixture.presenter.modalPickerDidSelectModelAtIndex(
                0, context: [StakingManageOption.pendingRewards] as NSArray
            )
            let expected = role == "validator" ? "validatorPayout" : "nominatorPayout"
            XCTAssertEqual(fixture.router.routes.last?.kind, expected)
        }
    }

    func testNominatorPayoutRoutesToConfiguredRewardAsset() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        try fixture.bond(role: "nominator")
        let reward = SendPresenterFixture.chainAsset(chainId: "rewards", symbol: "RWD", precision: 2)
        fixture.presenter.didReceive(rewardChainAsset: reward)
        fixture.presenter.modalPickerDidSelectModelAtIndex(0, context: [StakingManageOption.pendingRewards] as NSArray)
        XCTAssertEqual(fixture.router.routes.last?.asset, reward)
    }

    func testValidatorDetailsAreOnlyShownForValidatorState() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.modalPickerDidSelectModelAtIndex(0, context: [StakingManageOption.yourValidator] as NSArray)
        XCTAssertTrue(fixture.router.routes.isEmpty)
        try fixture.bond(role: "validator")
        fixture.presenter.modalPickerDidSelectModelAtIndex(0, context: [StakingManageOption.yourValidator] as NSArray)
        XCTAssertEqual(fixture.router.routes.last?.kind, "validatorInfo")
    }

    func testAnalyticsRoleControlsNominatorAndValidatorTabs() throws {
        for role in ["bonded", "nominator", "validator"] {
            let fixture = StakingPresenterFixture()
            fixture.select()
            try fixture.bond(role: role)
            fixture.presenter.performAnalyticsAction()
            let mode = try XCTUnwrap(fixture.router.analyticsModes.last)
            XCTAssertEqual(mode.contains(.accountIsNominator), role != "validator")
            XCTAssertEqual(mode.contains(.includeValidatorsTab), role == "nominator")
        }
    }

    func testAssetChangeClearsOldNominationAnalyticsFlag() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        try fixture.bond(role: "nominator")
        let next = SendPresenterFixture.chainAsset(chainId: "next", symbol: "NEXT", precision: 2)
        fixture.presenter.didReceive(newChainAsset: next)
        fixture.presenter.didReceive(selectedAddress: "Bob")
        fixture.presenter.didReceive(stashItem: nil)
        fixture.presenter.performAnalyticsAction()
        XCTAssertFalse(try XCTUnwrap(fixture.router.analyticsModes.last).contains(.includeValidatorsTab))
    }

    func testBondedValidatorSetupUsesDisplayedWalletAfterGlobalSelectionChanges() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        try fixture.bond()
        fixture.presenter.didReceive(payee: .controller)
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        SelectedWalletSettings.shared.internalValue = AccountGenerator.generateMetaAccount()
        fixture.presenter.performSetupValidatorsForBondedAction()
        XCTAssertEqual(fixture.router.routes.last?.kind, "setupValidators")
        XCTAssertEqual(fixture.router.routes.last?.wallet.metaId, fixture.wallet.metaId)
    }

    private func kind(_ option: StakingManageOption) -> String {
        switch option {
        case .stakingBalance: return "balance"
        case .parachainStakingBalance: return "parachain"
        case .pendingRewards: return "payout"
        case .rewardDestination: return "destination"
        case .setupValidators: return "setup"
        case .changeValidators: return "validators"
        case .controllerAccount: return "controller"
        case .yourValidator: return "validator"
        case .yourCollator: return "collator"
        }
    }
}
