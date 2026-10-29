@testable import fearless
import SoraFoundation
import UIKit
import XCTest

@MainActor
final class BalanceScreenCoverageTests: XCTestCase {
    func testBalanceControllerLoadsOutputOnce() {
        let output = BalanceScreenOutput()
        let controller = BalanceInfoViewController(output: output, localizationManager: nil)
        controller.loadViewIfNeeded()
        controller.loadViewIfNeeded()
        XCTAssertEqual(output.loads, 1)
    }

    func testBalanceHeaderShowsAmountAndDailyChange() {
        let layout = BalanceInfoViewLayout(frame: CGRect(x: 0, y: 0, width: 320, height: 80))
        layout.bind(viewModel: model("12 TOK", change: "+5% ($1)"))
        XCTAssertTrue(labels(layout).contains { $0.text == "12 TOK" && $0.alpha == 1 })
        XCTAssertTrue(labels(layout).contains { $0.text == "+5% ($1)" && $0.alpha == 1 })
    }

    func testLoadingBalanceClearsPreviousTextAndHidesLabels() {
        let layout = BalanceInfoViewLayout(frame: CGRect(x: 0, y: 0, width: 320, height: 80))
        layout.bind(viewModel: model("previous", change: "old change"))
        layout.bind(viewModel: nil)
        XCTAssertFalse(labels(layout).contains { $0.text == "previous" || $0.text == "old change" })
        XCTAssertTrue(labels(layout).allSatisfy { $0.alpha == 0 })
    }

    func testRepeatedBalanceLoadingDoesNotDuplicateSkeletons() {
        let layout = BalanceInfoViewLayout(frame: CGRect(x: 0, y: 0, width: 320, height: 80))
        layout.bind(viewModel: nil)
        let count = layout.subviews.count
        layout.bind(viewModel: nil)
        layout.didDisappearSkeleton()
        layout.didAppearSkeleton()
        XCTAssertEqual(layout.subviews.count, count)
    }

    func testBalanceLoadingBeforeLayoutResizesAndThenRestoresText() {
        let layout = BalanceInfoViewLayout()
        layout.bind(viewModel: nil)
        layout.frame = CGRect(x: 0, y: 0, width: 320, height: 80)
        layout.layoutIfNeeded()
        layout.didUpdateSkeletonLayout()
        XCTAssertTrue(layout.subviews.contains { $0.frame.size == layout.bounds.size })
        layout.bind(viewModel: model("new amount", change: nil))
        XCTAssertEqual(layout.subviews.count, 1)
        XCTAssertTrue(labels(layout).contains { $0.text == "new amount" && $0.alpha == 1 })
    }

    func testBalanceControllerForwardsReplacementAndClearedModels() {
        let controller = BalanceInfoViewController(output: BalanceScreenOutput(), localizationManager: nil)
        controller.loadViewIfNeeded()
        controller.didReceiveViewModel(model("old", change: nil))
        controller.didReceiveViewModel(model("new", change: nil))
        controller.viewDidLayoutSubviews()
        XCTAssertTrue(labels(controller.view).contains { $0.text == "new" })
        XCTAssertFalse(labels(controller.view).contains { $0.text == "old" })
        controller.didReceiveViewModel(nil)
        XCTAssertFalse(labels(controller.view).contains { $0.text == "new" })
    }

    func testBalanceKeepsFullAccessibilityAmountThroughCompactDisplayAndReuse() throws {
        let layout = BalanceInfoViewLayout()
        layout.bind(viewModel: BalanceInfoViewModel(
            dayChangeAttributedString: nil, balanceString: "$123.45M", infoButtonEnabled: false,
            balanceAccessibilityLabel: "$123,456,789"
        ))
        let amount = try XCTUnwrap(labels(layout).first { $0.text == "$123.45M" })
        XCTAssertEqual(amount.accessibilityLabel, "$123,456,789")
        layout.bind(viewModel: model("12 TOK", change: nil))
        XCTAssertEqual(amount.accessibilityLabel, "12 TOK")
        layout.bind(viewModel: nil)
        XCTAssertNil(amount.accessibilityLabel)
    }

    func testSummaryFitsNarrowAndWideHeadersWithoutShrinkingAccessibilityText() {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            UITraitCollection(preferredContentSizeCategory: category).performAsCurrent {
                for width in [CGFloat(288), 328, 560] {
                    withVisibleBalanceLayout(category: category) { layout in
                        XCTAssertEqual(layout.traitCollection.preferredContentSizeCategory, category)
                        layout.bind(viewModel: model("$123.45M", change: "-3.4% (<\u{00a0}$0.01)"))
                        for _ in 0 ..< 2 {
                            let size = layout.systemLayoutSizeFitting(
                                CGSize(width: width, height: 0),
                                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
                            )
                            layout.frame = CGRect(origin: .zero, size: CGSize(width: width, height: size.height))
                            layout.setNeedsLayout()
                            layout.layoutIfNeeded()
                        }
                        guard let amount = labels(layout).first(where: { $0.text == "$123.45M" }) else {
                            XCTFail("Balance amount is missing")
                            return
                        }
                        XCTAssertEqual(amount.numberOfLines, category.isAccessibilityCategory ? 0 : 1)
                        XCTAssertEqual(amount.adjustsFontSizeToFitWidth, !category.isAccessibilityCategory)
                        for label in labels(layout) {
                            XCTAssertLessThanOrEqual(label.frame.maxX, width)
                            XCTAssertGreaterThanOrEqual(label.bounds.height + 1, label.sizeThatFits(
                                CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)
                            ).height)
                        }
                    }
                }
            }
        }
    }

    func testLocksControllerInitializesAndRoutesCloseOncePerTap() {
        let output = BalanceLocksScreenOutput()
        let controller = BalanceLocksDetailViewController(
            output: output,
            isLegacyCrowdloanContext: false,
            localizationManager: nil
        )
        controller.loadViewIfNeeded()
        XCTAssertEqual(output.loads, 1)
        controller.rootView.navigationBar.backButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.closes, 1)
    }

    func testStakingAndPoolRowsKeepDistinctAmounts() async throws {
        let controller = try locksController()
        await controller.didReceiveStakingLocksViewModel(BalanceLocksDetailStakingViewModel(
            stakedViewModel: resource("stake"), unstakingViewModel: resource("unstake"),
            redeemableViewModel: resource("redeem")
        ))
        await controller.didReceivePoolLocksViewModel(BalanceLocksDetailPoolViewModel(
            stakedViewModel: resource("pool stake"), unstakingViewModel: resource("pool unstake"),
            redeemableViewModel: resource("pool redeem"), claimableViewModel: resource("claim")
        ))
        let view = controller.rootView
        let amounts = [view.stakingStakedRowView, view.stakingUnstakingRowView, view.stakingRedeemableRowView,
                       view.poolsStakedRowView, view.poolsUnstakingRowView, view.poolsRedeemableRowView,
                       view.poolsClaimableRowView].map(\.valueTop.text)
        XCTAssertEqual(amounts, ["stake-en", "unstake-en", "redeem-en", "pool stake-en",
                                 "pool unstake-en", "pool redeem-en", "claim-en"])
    }

    func testClearingStakingRowsStartsLoadingInsteadOfShowingOldAmounts() async throws {
        let controller = try locksController()
        await controller.didReceiveStakingLocksViewModel(BalanceLocksDetailStakingViewModel(
            stakedViewModel: resource("old"), unstakingViewModel: resource("old"),
            redeemableViewModel: resource("old")
        ))
        await controller.didReceiveStakingLocksViewModel(nil)
        for row in [controller.rootView.stakingStakedRowView, controller.rootView.stakingUnstakingRowView,
                    controller.rootView.stakingRedeemableRowView] {
            XCTAssertEqual(row.valueTop.alpha, 0)
        }
    }

    func testCrowdloanVisibilityCanBeRemovedAndRestored() async throws {
        let controller = try locksController()
        await controller.didReceiveCrowdloanLocksViewModel(resource("vesting"))
        XCTAssertFalse(controller.rootView.crowdloansView.isHidden)
        await controller.didReceiveCrowdloanLocksViewModel(nil)
        XCTAssertTrue(controller.rootView.crowdloansView.isHidden)
        await controller.didReceiveCrowdloanLocksViewModel(resource("replacement"))
        XCTAssertFalse(controller.rootView.crowdloansView.isHidden)
        XCTAssertEqual(controller.rootView.crowdloansView.valueTop.text, "replacement-en")
    }

    func testVestingHintReplacesAndClearsThePreviousHint() async throws {
        let controller = try locksController()
        await controller.didReceiveVestingHint("first")
        await controller.didReceiveCrowdloanLocksViewModel(resource("vesting"))
        XCTAssertEqual(controller.rootView.crowdloansView.valueBottom.text, "first")
        await controller.didReceiveVestingHint("second")
        XCTAssertEqual(controller.rootView.crowdloansView.valueBottom.text, "second")
        await controller.didReceiveVestingHint(nil)
        XCTAssertNil(controller.rootView.crowdloansView.valueBottom.text)
    }

    func testVestingHintRemainsVisibleWhenPriceIsAbsent() async throws {
        let controller = try locksController()
        await controller.didReceiveCrowdloanLocksViewModel(resource("vesting"))
        await controller.didReceiveVestingHint("Asset Hub timing")
        XCTAssertFalse(controller.rootView.crowdloansView.valueBottom.isHidden)
    }

    func testOtherLockRowsBindTheirOwnValues() async throws {
        let controller = try locksController()
        await controller.didReceiveGovernanceLocksViewModel(resource("governance"))
        await controller.didReceiveLiquidityPoolLocksViewModel(resource("liquidity"))
        await controller.didReceiveAssetFrozenViewModel(resource("frozen"))
        await controller.didReceiveAssetBlockedViewModel(resource("blocked"))
        await controller.didReceiveTotalLocksViewModel(resource("total"))
        XCTAssertEqual(controller.rootView.governanceView.valueTop.text, "governance-en")
        XCTAssertEqual(controller.rootView.liquidityPoolsView.valueTop.text, "liquidity-en")
        XCTAssertEqual(controller.rootView.frozenView.valueTop.text, "frozen-en")
        XCTAssertEqual(controller.rootView.blockedView.valueTop.text, "blocked-en")
        XCTAssertEqual(controller.rootView.totalView.valueTop.text, "total-en")
    }

    func testLocaleChangeRebindsTotalAsWellAsIndividualLocks() async throws {
        let controller = try locksController()
        await controller.didReceiveTotalLocksViewModel(resource("total"))
        await controller.didReceiveGovernanceLocksViewModel(resource("governance"))
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de"))
        controller.applyLocalization()
        await drain()
        XCTAssertEqual(controller.rootView.totalView.valueTop.text, "total-de")
        XCTAssertEqual(controller.rootView.governanceView.valueTop.text, "governance-de")
    }

    func testControllerPropagatesSelectedLocaleToSectionTitles() async throws {
        let controller = try locksController()
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de"))
        controller.applyLocalization()
        await drain()
        XCTAssertEqual(controller.rootView.locale.identifier, "de")
        XCTAssertEqual(
            controller.rootView.totalView.titleLabel.text,
            R.string.localizable.commonTotal(preferredLanguages: ["de"])
        )
    }

    private func locksController() throws -> BalanceLocksDetailViewController {
        let controller = try BalanceLocksDetailViewController(
            output: BalanceLocksScreenOutput(), isLegacyCrowdloanContext: false,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        controller.loadViewIfNeeded()
        return controller
    }

    private func resource(_ prefix: String) -> LocalizableResource<BalanceViewModelProtocol> {
        LocalizableResource { locale in
            BalanceViewModel(amount: "\(prefix)-\(locale.identifier)", price: nil)
        }
    }

    private func model(_ amount: String, change: String?) -> BalanceInfoViewModel {
        BalanceInfoViewModel(
            dayChangeAttributedString: change.map(NSAttributedString.init(string:)),
            balanceString: amount,
            infoButtonEnabled: true
        )
    }

    private func labels(_ view: UIView) -> [UILabel] {
        (view as? UILabel).map { [$0] } ?? view.subviews.flatMap { labels($0) }
    }

    private func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

private extension BalanceScreenCoverageTests {
    func withVisibleBalanceLayout(
        category: UIContentSizeCategory, checks: (BalanceInfoViewLayout) -> Void
    ) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        XCTAssertNotNil(scene, "Accessibility layout needs a live window scene")
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: .zero)
        if #available(iOS 17.0, *) {
            window.traitOverrides.preferredContentSizeCategory = category
        }
        let parent = UIViewController()
        let child = UIViewController()
        parent.addChild(child)
        parent.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: category), forChild: child)
        let layout = BalanceInfoViewLayout()
        child.view = layout
        parent.view.addSubview(layout)
        child.didMove(toParent: parent)
        window.rootViewController = parent
        window.makeKeyAndVisible()
        parent.view.layoutIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        checks(layout)
        window.isHidden = true
        window.rootViewController = nil
    }
}

final class BalanceScreenOutput: BalanceInfoViewOutput {
    var loads = 0
    func didLoad(view _: BalanceInfoViewInput) {
        loads += 1
    }
}

final class BalanceLocksScreenOutput: BalanceLocksDetailViewOutput {
    var loads = 0
    var closes = 0
    func didLoad(view _: BalanceLocksDetailViewInput) {
        loads += 1
    }

    func didTapCloseButton() {
        closes += 1
    }
}
