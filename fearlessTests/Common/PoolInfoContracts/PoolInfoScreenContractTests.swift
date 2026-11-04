import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class PoolInfoScreenContractTests: XCTestCase {
    private func screen() throws -> (StakingPoolInfoViewController, PoolInfoScreenOutput, PoolInfoFixture) {
        let output = PoolInfoScreenOutput()
        let view = try StakingPoolInfoViewController(output: output, localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        view.loadViewIfNeeded()
        view.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        view.view.layoutIfNeeded()
        return try (view, output, PoolInfoFixture())
    }

    func testLoadingAndAppearanceNotifyThePresenter() throws {
        let (view, output, _) = try screen()
        view.viewWillAppear(false)
        XCTAssertEqual(output.events, ["load", "appear"])
    }

    func testCloseButtonDispatchesOneDismissal() throws {
        let (view, output, _) = try screen()
        view.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "close"])
    }

    func testReviewRendersIdentityStakeAndMemberDetails() throws {
        let (view, _, f) = try screen()
        let model = try f.model()
        view.didReceive(viewModel: model)
        XCTAssertEqual(view.rootView.indexView.valueLabel.text, "17")
        XCTAssertEqual(view.rootView.nameView.valueLabel.text, "Example pool")
        XCTAssertEqual(view.rootView.stateView.valueLabel.text, "Open")
        XCTAssertEqual(view.rootView.membersCountView.valueLabel.text, "2")
        XCTAssertEqual(view.rootView.stakedView.valueTop.text, model.stakedAmountViewModel?.amount)
        XCTAssertEqual(view.rootView.stakedView.valueBottom.text, model.stakedAmountViewModel?.price)
        XCTAssertEqual(view.rootView.validatorsView.valueLabel.attributedText, model.validatorsCountAttributedString)
    }

    func testReviewRendersAllRoleAddresses() throws {
        let (view, _, f) = try screen()
        let model = try f.model()
        view.didReceive(viewModel: model)
        XCTAssertEqual(view.rootView.roleDepositorView.subtitle, model.depositorName)
        XCTAssertEqual(view.rootView.roleRootView.subtitle, model.rootName)
        XCTAssertEqual(view.rootView.roleNominatorView.subtitle, model.nominatorName)
        XCTAssertEqual(view.rootView.roleBouncerView.subtitle, model.bouncerName)
    }

    func testRebindingReplacesOldPoolMetadata() throws {
        let (view, _, f) = try screen()
        try view.didReceive(viewModel: f.model())
        try view.didReceive(viewModel: f.model(pool: f.pool(id: "18", state: "Blocked", name: "Replacement", members: "99")))
        XCTAssertEqual(view.rootView.indexView.valueLabel.text, "18")
        XCTAssertEqual(view.rootView.nameView.valueLabel.text, "Replacement")
        XCTAssertEqual(view.rootView.stateView.valueLabel.text, "Blocked")
        XCTAssertEqual(view.rootView.membersCountView.valueLabel.text, "99")
    }

    func testUnchangedRootReviewHidesSaveButton() throws {
        let (view, _, f) = try screen()
        try view.didReceive(viewModel: f.model())
        XCTAssertTrue(view.rootView.saveRolesButton.isHidden)
    }

    func testRootEditShowsSaveAndRestoringOriginalRolesHidesIt() throws {
        let (view, _, f) = try screen()
        var roles = try f.pool().info.roles
        roles.nominator = Data(repeating: 7, count: 32)
        try view.didReceive(viewModel: f.model(roles: roles))
        XCTAssertFalse(view.rootView.saveRolesButton.isHidden)
        try view.didReceive(viewModel: f.model())
        XCTAssertTrue(view.rootView.saveRolesButton.isHidden)
    }

    func testNominatorControlDispatchesItsRole() throws {
        let (view, output, f) = try screen()
        try view.didReceive(viewModel: f.model())
        view.rootView.roleNominatorView.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "nominator"])
    }

    func testBouncerControlDispatchesItsRole() throws {
        let (view, output, f) = try screen()
        try view.didReceive(viewModel: f.model())
        view.rootView.roleBouncerView.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "bouncer"])
    }

    func testRootControlDispatchesItsRole() throws {
        let (view, output, f) = try screen()
        try view.didReceive(viewModel: f.model())
        view.rootView.roleRootView.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "root"])
    }

    func testSaveControlDispatchesReviewedEditsOnce() throws {
        let (view, output, f) = try screen()
        var roles = try f.pool().info.roles
        roles.nominator = Data(repeating: 7, count: 32)
        try view.didReceive(viewModel: f.model(roles: roles))
        view.rootView.saveRolesButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "save"])
    }

    func testRepeatedRootRebindingDoesNotDuplicateActions() throws {
        let (view, output, f) = try screen()
        for _ in 0 ..< 4 {
            try view.didReceive(viewModel: f.model())
        }
        view.rootView.roleNominatorView.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "nominator"])
    }

    func testNonRootReviewDoesNotOfferRoleEditingActions() throws {
        let (view, output, f) = try screen()
        try view.didReceive(viewModel: f.model(pool: f.pool(root: Data(repeating: 9, count: 32))))
        view.rootView.roleNominatorView.sendActions(for: .touchUpInside)
        view.rootView.roleBouncerView.sendActions(for: .touchUpInside)
        view.rootView.roleRootView.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "copy", "copy", "copy"])
    }

    func testLosingRootAuthorityRemovesStaleRoleActions() throws {
        let (view, output, f) = try screen()
        try view.didReceive(viewModel: f.model())
        try view.didReceive(viewModel: f.model(pool: f.pool(root: Data(repeating: 9, count: 32))))
        view.rootView.roleNominatorView.sendActions(for: .touchUpInside)
        view.rootView.roleBouncerView.sendActions(for: .touchUpInside)
        view.rootView.roleRootView.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "copy", "copy", "copy"])
    }

    func testLosingRootAuthorityRemovesStaleSaveAction() throws {
        let (view, output, f) = try screen()
        var roles = try f.pool().info.roles
        roles.nominator = Data(repeating: 7, count: 32)
        try view.didReceive(viewModel: f.model(roles: roles))
        try view.didReceive(viewModel: f.model(pool: f.pool(root: Data(repeating: 9, count: 32))))
        view.rootView.saveRolesButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load"])
    }

    func testNonRootCannotBeOfferedSaveForChangedRoles() throws {
        let (view, _, f) = try screen()
        let pool = try f.pool(root: Data(repeating: 9, count: 32))
        var roles = pool.info.roles
        roles.nominator = Data(repeating: 7, count: 32)
        try view.didReceive(viewModel: f.model(pool: pool, roles: roles))
        XCTAssertTrue(view.rootView.saveRolesButton.isHidden)
    }

    func testCopyCompletionUsesTheCurrentPresenter() throws {
        let (view, output, f) = try screen()
        try view.didReceive(viewModel: f.model(pool: f.pool(root: Data(repeating: 9, count: 32))))
        view.rootView.roleDepositorView.onCopied?()
        XCTAssertEqual(output.events, ["load", "copy"])
    }

    func testActiveStatusShowsCurrentEra() throws {
        let (view, _, _) = try screen()
        view.didReceive(status: .active(era: 42))
        XCTAssertFalse(view.rootView.statusView.isHidden)
        XCTAssertTrue(view.rootView.statusView.valueView.detailsLabel.text?.contains("42") == true)
        XCTAssertEqual(
            view.rootView.statusView.titleView.titleLabel.text,
            R.string.localizable.stakingNominatorStatusActive(preferredLanguages: ["en"]).uppercased()
        )
    }

    func testInactiveStatusReplacesActiveEraAndTitle() throws {
        let (view, _, _) = try screen()
        view.didReceive(status: .active(era: 42))
        view.didReceive(status: .inactive(era: 43))
        XCTAssertFalse(view.rootView.statusView.isHidden)
        XCTAssertTrue(view.rootView.statusView.valueView.detailsLabel.text?.contains("43") == true)
        XCTAssertEqual(
            view.rootView.statusView.titleView.titleLabel.text,
            R.string.localizable.stakingNominatorStatusInactive(preferredLanguages: ["en"]).uppercased()
        )
    }

    func testUnknownStatusHidesStaleStatusAndEra() throws {
        let (view, _, _) = try screen()
        view.didReceive(status: .active(era: 42))
        view.didReceive(status: .undefined)
        XCTAssertTrue(view.rootView.statusView.isHidden)
        XCTAssertEqual(view.rootView.statusView.valueView.detailsLabel.text, "")
    }

    func testAbsentStatusHidesStaleStatusAndEra() throws {
        let (view, _, _) = try screen()
        view.didReceive(status: .active(era: 42))
        view.didReceive(status: nil)
        XCTAssertTrue(view.rootView.statusView.isHidden)
        XCTAssertEqual(view.rootView.statusView.valueView.detailsLabel.text, "")
    }

    func testWaitingWithoutEstimateClearsPriorEra() throws {
        let (view, _, _) = try screen()
        view.didReceive(status: .active(era: 42))
        view.didReceive(status: .waiting(eraCountdown: nil, nominationEra: 42))
        XCTAssertFalse(view.rootView.statusView.isHidden)
        XCTAssertEqual(view.rootView.statusView.valueView.detailsLabel.text, "")
        XCTAssertEqual(
            view.rootView.statusView.titleView.titleLabel.text,
            R.string.localizable.stakingNominatorStatusWaiting(preferredLanguages: ["en"]).uppercased()
        )
    }

    func testMissingValidatorsShowsSelectionPrompt() throws {
        let (view, _, _) = try screen()
        view.didReceive(status: .validatorsNotSelected)
        XCTAssertFalse(view.rootView.statusView.isHidden)
        XCTAssertEqual(
            view.rootView.statusView.titleView.titleLabel.text,
            R.string.localizable.stakingSetValidatorsMessage(preferredLanguages: ["en"]).uppercased()
        )
    }

    func testLocalizationUpdatesRoleAndDetailLabels() throws {
        let (view, _, _) = try screen()
        view.rootView.locale = Locale(identifier: "en")
        XCTAssertEqual(view.rootView.roleNominatorView.title, R.string.localizable.poolStakingNominator(preferredLanguages: ["en"]))
        XCTAssertEqual(view.rootView.roleBouncerView.title, R.string.localizable.poolStakingBouncer(preferredLanguages: ["en"]))
        XCTAssertEqual(view.rootView.indexView.titleLabel.text, R.string.localizable.indexCommon(preferredLanguages: ["en"]))
    }

    func testLoadingKeepsCloseNavigationInteractive() throws {
        let (view, output, _) = try screen()
        view.didStartLoading()
        XCTAssertFalse(view.shouldDisableInteractionWhenLoading)
        XCTAssertTrue(view.rootView.navigationBar.backButton.isUserInteractionEnabled)
        view.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.events, ["load", "close"])
        view.didStopLoading()
    }
}
