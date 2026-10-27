import SoraFoundation
import SSFUtils
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class StakingMainControllerCoverageTests: XCTestCase {
    func testKeyboardHideAfterFocusLeavesRestoresActionButtonPosition() throws {
        let view = controller()
        view.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        view.didReceiveStakingState(viewModel: .noStash(viewModel: estimate(), alerts: []))
        let responder = StakingFirstResponderStub()
        responder.responding = true
        view.view.addSubview(responder)
        view.view.layoutIfNeeded()
        let button = try XCTUnwrap(view.view.subviews.compactMap { $0 as? TriangularedButton }.first)
        let initial = button.frame.maxY
        view.updateWhileKeyboardFrameChanging(CGRect(x: 0, y: 544, width: 390, height: 300))
        view.view.layoutIfNeeded()
        XCTAssertLessThan(button.frame.maxY, initial)
        responder.responding = false
        view.updateWhileKeyboardFrameChanging(.zero)
        view.view.layoutIfNeeded()
        XCTAssertEqual(button.frame.maxY, initial, accuracy: 0.1)
    }

    func testStateUpdatesBeforeLoadingDoNotCreateTheView() {
        let view = StakingMainViewController(nib: R.nib.stakingMainViewController)
        view.didReceiveStakingState(viewModel: .undefined)
        view.didReceive(viewModel: header())
        view.didRecieveNetworkStakingInfo(viewModel: nil)
        view.applyLocalization()
        XCTAssertFalse(view.isViewLoaded)
    }

    func testHeaderBindingDisplaysSelectedAssetBalanceAndNetwork() {
        let view = controller()
        view.didReceive(viewModel: header())
        XCTAssertEqual(view.assetSelectionView.title, "DOT")
        XCTAssertEqual(view.assetSelectionView.subtitle, "12 DOT")
        XCTAssertTrue(labels(view.view).contains { $0.contains("Polkadot") })
        view.didReceive(viewModel: StakingMainViewModel(
            address: "Bob",
            chainName: "Kusama",
            assetName: "KSM",
            assetIcon: nil,
            balanceViewModel: nil
        ))
        XCTAssertEqual(view.assetSelectionView.title, "KSM")
        XCTAssertNil(view.assetSelectionView.subtitle)
    }

    func testNominatorRebindingReusesStateViewAndRefreshesAmounts() throws {
        let view = controller()
        view.didReceiveStakingState(viewModel: nominator(amount: "10 DOT"))
        let original = try XCTUnwrap(descendants(view.view).compactMap { $0 as? NominatorStateView }.first)
        view.didReceiveStakingState(viewModel: nominator(amount: "20 DOT"))
        let current = descendants(view.view).compactMap { $0 as? NominatorStateView }
        XCTAssertEqual(current.count, 1)
        XCTAssertTrue(current.first === original)
        XCTAssertTrue(labels(view.view).contains("20 DOT"))
        XCTAssertFalse(labels(view.view).contains("10 DOT"))
    }

    func testSwitchingFromNominatorToValidatorRemovesOldStateView() {
        let view = controller()
        view.didReceiveStakingState(viewModel: nominator())
        view.didReceiveStakingState(viewModel: validator())
        XCTAssertTrue(descendants(view.view).compactMap { $0 as? NominatorStateView }.isEmpty)
        XCTAssertEqual(descendants(view.view).compactMap { $0 as? ValidatorStateView }.count, 1)
        XCTAssertTrue(labels(view.view).contains("30 DOT"))
    }

    func testUndefinedStateClearsStaleAlertsAndAnalytics() throws {
        let view = controller()
        view.didReceiveStakingState(viewModel: nominator(alerts: [.bondedSetValidators], analytics: widget()))
        view.didReceiveStakingState(viewModel: .undefined)
        let alerts = try XCTUnwrap(descendants(view.view).compactMap { $0 as? AlertsView }.first)
        let analytics = try XCTUnwrap(descendants(view.view).compactMap { $0 as? RewardAnalyticsWidgetView }
            .first)
        XCTAssertFalse(isVisible(alerts))
        XCTAssertFalse(isVisible(analytics))
        XCTAssertTrue(descendants(view.view).compactMap { $0 as? NominatorStateView }.isEmpty)
    }

    func testNoStashStateClearsAnalyticsFromPreviousWallet() throws {
        let view = controller()
        view.didReceiveStakingState(viewModel: nominator(analytics: widget()))
        view.didReceiveStakingState(viewModel: .noStash(viewModel: estimate(), alerts: []))
        let analytics = try XCTUnwrap(descendants(view.view).compactMap { $0 as? RewardAnalyticsWidgetView }
            .first)
        XCTAssertFalse(isVisible(analytics))
        XCTAssertEqual(descendants(view.view).compactMap { $0 as? RewardEstimationView }.count, 1)
    }

    func testNetworkExpansionDelegatesOnlyChangedStates() {
        let spy = StakingPresenterSpy()
        let view = controller(presenter: spy)
        view.expandNetworkInfoView(false)
        view.expandNetworkInfoView(false)
        view.expandNetworkInfoView(true)
        XCTAssertEqual(spy.expansions, [false, true])
    }

    func testHeaderAndStateActionsReachMatchingPresenterMethods() {
        let spy = StakingPresenterSpy()
        let view = controller(presenter: spy)
        view.actionIcon()
        view.actionAssetSelection()
        view.stakingStateViewDidReceiveMoreAction(NominatorStateView())
        view.stakingStateViewDidReceiveStatusAction(NominatorStateView())
        view.stakingStateViewDidReceiveStatusAction(ValidatorStateView())
        view.didReceiveStatusAction()
        XCTAssertEqual(spy.actions, ["account", "asset", "manage", "nomination", "validation", "delegation"])
    }

    func testAlertActionsRouteWithoutTreatingWaitingAsActionable() {
        let spy = StakingPresenterSpy()
        let view = controller(presenter: spy)
        let alerts: [StakingAlert] = [
            .nominatorChangeValidators,
            .nominatorAllOversubscribed,
            .bondedSetValidators,
            .nominatorLowStake(LocalizableResource { _ in "Low" }),
            .redeemUnbonded(LocalizableResource { _ in "Redeem" }),
            .waitingNextEra
        ]
        alerts.forEach(view.didSelectStakingAlert)
        XCTAssertEqual(spy.actions, ["change", "change", "setupValidators", "bondMore", "redeem"])
    }

    func testEstimationInputPreservesDecimalAndClearsNilToZero() throws {
        let spy = StakingPresenterSpy()
        let view = controller(presenter: spy)
        let reward = try XCTUnwrap(R.nib.rewardEstimationView(owner: nil))
        view.rewardEstimationView(reward, didChange: 1.25)
        view.rewardEstimationView(reward, didChange: nil)
        view.rewardEstimationView(reward, didSelect: 0.5)
        view.rewardEstimationDidRequestInfo(reward)
        XCTAssertEqual(spy.amounts, [1.25, 0])
        XCTAssertEqual(spy.percentages, [0.5])
        XCTAssertEqual(spy.actions, ["rewardInfo"])
    }

    func testStorySelectionAndEmptyDelegationTableKeepTheirIndicesAndSizing() {
        let spy = StakingPresenterSpy()
        let view = controller(presenter: spy)
        let collection = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        view.collectionView(collection, didSelectItemAt: IndexPath(row: 2, section: 0))
        XCTAssertEqual(spy.stories, [2])
        XCTAssertGreaterThan(view.collectionView(collection, numberOfItemsInSection: 0), 0)
        XCTAssertEqual(view.tableView(UITableView(), numberOfRowsInSection: 0), 0)
        XCTAssertEqual(view.tableView(UITableView(), heightForRowAt: IndexPath(row: 0, section: 0)), 200)
    }

    func testActionButtonVisibilityReturnsScrollInsetToItsBaseAfterStateChange() throws {
        let view = controller()
        let scroll = try XCTUnwrap(descendants(view.view).compactMap { $0 as? UIScrollView }.first)
        let initial = scroll.contentInset.bottom
        view.didReceiveStakingState(viewModel: .noStash(viewModel: estimate(), alerts: []))
        XCTAssertGreaterThan(scroll.contentInset.bottom, initial)
        view.didReceiveStakingState(viewModel: nominator())
        XCTAssertEqual(scroll.contentInset.bottom, initial)
    }
}

private extension StakingMainControllerCoverageTests {
    func controller(presenter: StakingPresenterSpy = StakingPresenterSpy()) -> StakingMainViewController {
        let view = StakingMainViewController(nib: R.nib.stakingMainViewController)
        view.presenter = presenter
        view.uiFactory = UIFactory()
        view.iconGenerator = UniversalIconGenerator()
        view.amountFormatterFactory = AssetBalanceFormatterFactory()
        view.loadViewIfNeeded()
        return view
    }

    func header() -> StakingMainViewModel {
        StakingMainViewModel(
            address: "Alice",
            chainName: "Polkadot",
            assetName: "DOT",
            assetIcon: nil,
            balanceViewModel: LocalizableResource { _ in "12 DOT" }
        )
    }

    func nominator(
        amount: String = "10 DOT",
        alerts: [StakingAlert] = [],
        analytics: LocalizableResource<RewardAnalyticsWidgetViewModel>? = nil
    )
        -> StakingViewState {
        .nominator(viewModel: LocalizableResource { _ in
            NominationViewModel(
                totalStakedAmount: amount,
                totalStakedPrice: "$30",
                totalRewardAmount: "1 DOT",
                totalRewardPrice: "$3",
                status: .active(era: 2),
                hasPrice: true,
                redeemableViewModel: nil,
                unstakingViewModel: nil,
                rewardViewTitle: "Rewards"
            )
        }, alerts: alerts, analyticsViewModel: analytics)
    }

    func validator() -> StakingViewState {
        .validator(viewModel: LocalizableResource { _ in
            ValidationViewModel(
                totalStakedAmount: "30 DOT",
                totalStakedPrice: "$90",
                totalRewardAmount: "2 DOT",
                totalRewardPrice: "$6",
                status: .inactive(era: 3),
                hasPrice: true
            )
        }, alerts: [], analyticsViewModel: nil)
    }

    func estimate() -> StakingEstimationViewModel {
        let asset = ChainModelGenerator.generateAssetWithId("0", symbol: "DOT", assetPresicion: 2)
        let chainAsset = ChainAsset(chain: ChainModelGenerator.generate(count: 1)[0], asset: asset)
        return StakingEstimationViewModel(assetBalance: LocalizableResource { _ in
            AssetBalanceViewModel(
                symbol: "DOT",
                balance: "10 DOT",
                fiatBalance: nil,
                price: nil,
                iconViewModel: nil,
                selectable: false
            )
        }, rewardViewModel: nil, assetInfo: chainAsset.assetDisplayInfo, inputLimit: 10, amount: 1)
    }

    func widget() -> LocalizableResource<RewardAnalyticsWidgetViewModel> {
        LocalizableResource { _ in
            RewardAnalyticsWidgetViewModel(
                summary: AnalyticsSummaryRewardViewModel(
                    title: "Week",
                    tokenAmount: "2 DOT",
                    usdAmount: "$6"
                ),
                chartData: ChartData(
                    amounts: [.init(value: 2, selected: false, filled: true)],
                    xAxisValues: ["Today"],
                    bottomYValue: "0",
                    averageAmountValue: 2,
                    averageAmountText: "2 DOT"
                )
            )
        }
    }

    func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    func labels(_ view: UIView) -> [String] {
        descendants(view).compactMap { ($0 as? UILabel)?.text }
    }

    func isVisible(_ view: UIView) -> Bool {
        if view.isHidden {
            return false
        }
        return view.superview.map(isVisible) ?? true
    }
}

private final class StakingPresenterSpy: StakingMainPresenterProtocol {
    var actions: [String] = []
    var expansions: [Bool] = []
    var amounts: [Decimal] = []
    var percentages: [Float] = []
    var stories: [Int] = []
    func didTriggerViewWillAppear() {
        actions.append("appear")
    }

    func didTriggerViewWillDisappear() {
        actions.append("disappear")
    }

    func setup() {
        actions.append("setup")
    }

    func performAssetSelection() {
        actions.append("asset")
    }

    func performMainAction() {
        actions.append("main")
    }

    func performParachainMainAction(for _: ParachainStakingDelegationInfo) {
        actions.append("parachainMain")
    }

    func performAccountAction() {
        actions.append("account")
    }

    func performManageStakingAction() {
        actions.append("manage")
    }

    func performParachainManageStakingAction(for _: ParachainStakingDelegationInfo) {
        actions.append("parachainManage")
    }

    func performNominationStatusAction() {
        actions.append("nomination")
    }

    func performValidationStatusAction() {
        actions.append("validation")
    }

    func performDelegationStatusAction() {
        actions.append("delegation")
    }

    func performRewardInfoAction() {
        actions.append("rewardInfo")
    }

    func performChangeValidatorsAction() {
        actions.append("change")
    }

    func performSetupValidatorsForBondedAction() {
        actions.append("setupValidators")
    }

    func performBondMoreAction() {
        actions.append("bondMore")
    }

    func performRedeemAction() {
        actions.append("redeem")
    }

    func performAnalyticsAction() {
        actions.append("analytics")
    }

    func updateAmount(_ newValue: Decimal) {
        amounts.append(newValue)
    }

    func selectAmountPercentage(_ percentage: Float) {
        percentages.append(percentage)
    }

    func selectStory(at index: Int) {
        stories.append(index)
    }

    func networkInfoViewDidChangeExpansion(isExpanded: Bool) {
        expansions.append(isExpanded)
    }
}

private final class StakingFirstResponderStub: UIView {
    var responding = false
    override var isFirstResponder: Bool {
        responding
    }
}
