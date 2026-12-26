import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class PoolMainScreenCoverageTests: XCTestCase {
    func testNominatorAndUnstakedStatesToggleExclusiveContent() {
        let view = StakingPoolMainViewLayout()
        for isStaking in [false, true, false] {
            view.bind(nominatorStateViewModel: isStaking ? nomination() : nil)
            XCTAssertEqual(view.nominatorStateView.isHidden, !isStaking)
            XCTAssertEqual(view.rewardCalculatorView.isHidden, isStaking)
            XCTAssertEqual(view.startStakingButton.isHidden, isStaking)
        }
    }

    func testChainAndBalanceBindingUseCurrentValues() {
        let view = StakingPoolMainViewLayout()
        view.bind(chainAsset: chainAsset())
        view.bind(balanceViewModel: BalanceViewModel(amount: "12 DOT", price: "$36"))
        XCTAssertEqual(view.assetSelectionView.title, "DOT")
        XCTAssertEqual(view.assetSelectionView.subtitle, "12 DOT")
        view.bind(balanceViewModel: BalanceViewModel(amount: "0 DOT", price: nil))
        XCTAssertEqual(view.assetSelectionView.subtitle, "0 DOT")
    }

    func testLocaleChangeRefreshesBoundNetworkValues() {
        let view = StakingPoolMainViewLayout()
        view.locale = Locale(identifier: "en")
        view.bind(viewModels: [LocalizableResource { locale in
            NetworkInfoContentViewModel(title: "Network", value: "value-\(locale.identifier)", details: nil)
        }])
        view.locale = Locale(identifier: "ja")
        XCTAssertTrue(labels(view.networkInfoView).contains("value-ja"))
        XCTAssertEqual(
            view.networkInfoView.titleControl.titleLabel.text,
            R.string.localizable.poolStakingTitle(preferredLanguages: ["ja"])
        )
    }

    func testLocaleChangeRefreshesNominatorValues() {
        let view = StakingPoolMainViewLayout()
        view.locale = Locale(identifier: "en")
        view.bind(nominatorStateViewModel: nomination())
        view.locale = Locale(identifier: "ja")
        XCTAssertEqual(view.nominatorStateView.stakeAmountView.valueLabel.text, "stake-ja")
    }

    func testPoolNetworkStoriesHaveOneCollapsedHeightConstraint() {
        let view = StakingPoolMainViewLayout()
        let constraints = view.networkInfoView.collectionView.constraints.filter {
            $0.firstAttribute == .height && $0.secondItem == nil && $0.relation == .equal && $0.isActive
        }
        XCTAssertEqual(constraints.count, 1)
        XCTAssertEqual(constraints.first?.constant, 0)
    }

    func testLocaleSetsPoolTitleAndStartButton() {
        let view = StakingPoolMainViewLayout()
        for language in ["en", "ja"] {
            view.locale = Locale(identifier: language)
            XCTAssertEqual(
                view.titleLabel.text,
                R.string.localizable.commonStaking(preferredLanguages: [language])
            )
            XCTAssertEqual(
                view.startStakingButton.imageWithTitleView?.title,
                R.string.localizable.stakingStartTitle(preferredLanguages: [language])
            )
        }
    }

    func testLoadConfiguresDelegatesAndHidesUnneededStories() {
        let output = PoolMainOutputSpy()
        let view = controller(output: output)
        view.loadViewIfNeeded()
        XCTAssertEqual(output.actions, ["load"])
        XCTAssertTrue(view.rootView.networkInfoView.collectionView.isHidden)
        XCTAssertTrue(view.rootView.networkInfoView.delegate === view)
        XCTAssertTrue(view.rootView.rewardCalculatorView.delegate === view)
    }

    func testSelectionAndMainButtonsReachMatchingActions() {
        let output = PoolMainOutputSpy()
        let view = controller(output: output)
        view.rootView.assetSelectionView.sendActions(for: .touchUpInside)
        view.rootView.startStakingButton.sendActions(for: .touchUpInside)
        view.rootView.walletSelectionButton.sendActions(for: .touchUpInside)
        view.rootView.nominatorStateView.moreButton.sendActions(for: .touchUpInside)
        view.rootView.nominatorStateView.statusButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.actions, ["load", "asset", "start", "account", "stakeInfo", "status"])
    }

    func testRewardInputPreservesFractionAndClearsMissingAmount() {
        let output = PoolMainOutputSpy()
        let view = controller(output: output)
        view.rewardCalculatorView(view.rootView.rewardCalculatorView, didChange: 2.25)
        view.rewardCalculatorView(view.rootView.rewardCalculatorView, didChange: nil)
        view.rewardCalculatorView(view.rootView.rewardCalculatorView, didSelect: 0.75)
        view.rewardCalculatorDidRequestInfo(view.rootView.rewardCalculatorView)
        XCTAssertEqual(output.amounts, [2.25, 0])
        XCTAssertEqual(output.percentages, [0.75])
        XCTAssertEqual(output.actions, ["load", "rewardInfo"])
    }

    func testNetworkExpansionNotifiesOnlyTransitions() {
        let output = PoolMainOutputSpy()
        let view = controller(output: output)
        view.rootView.networkInfoView.setExpanded(false, animated: false)
        view.rootView.networkInfoView.setExpanded(false, animated: false)
        view.rootView.networkInfoView.setExpanded(true, animated: false)
        XCTAssertEqual(output.expansions, [false, true])
    }

    func testControllerForwardsAssetBalanceAndStakingState() {
        let view = controller()
        view.didReceiveChainAsset(chainAsset())
        view.didReceiveBalanceViewModel(BalanceViewModel(amount: "12 DOT", price: nil))
        view.didReceiveNominatorStateViewModel(nomination())
        XCTAssertEqual(view.rootView.assetSelectionView.title, "DOT")
        XCTAssertEqual(view.rootView.assetSelectionView.subtitle, "12 DOT")
        XCTAssertFalse(view.rootView.nominatorStateView.isHidden)
        view.didReceiveNominatorStateViewModel(nil)
        XCTAssertFalse(view.rootView.startStakingButton.isHidden)
    }

    func testControllerForwardsNetworkRowsAndLocalization() {
        let view = controller()
        view.didReceiveNetworkInfoViewModels([LocalizableResource { _ in
            NetworkInfoContentViewModel(title: "Minimum", value: "1 DOT", details: nil)
        }])
        view.applyLocalization()
        XCTAssertTrue(labels(view.rootView.networkInfoView).contains("1 DOT"))
        XCTAssertEqual(view.rootView.locale, view.selectedLocale)
    }

    func testKeyboardHandlerIsInstalledOnceAndRemovedOnDisappear() {
        let view = controller()
        view.viewWillAppear(false)
        let first = view.keyboardHandler
        XCTAssertNotNil(first)
        view.viewWillAppear(false)
        XCTAssertTrue(first === view.keyboardHandler)
        view.viewDidDisappear(false)
        XCTAssertNil(view.keyboardHandler)
    }

    func testKeyboardInsetAccountsForTabBarOnlyWhenVisible() {
        let view = controller()
        let tabs = UITabBarController()
        tabs.viewControllers = [view]
        tabs.loadViewIfNeeded()
        tabs.tabBar.frame.size.height = 49
        XCTAssertEqual(view.offsetFromKeyboardWithInset(300), -49)
        XCTAssertEqual(view.offsetFromKeyboardWithInset(0), 0)
        XCTAssertNotNil(view.target)
    }
}

private extension PoolMainScreenCoverageTests {
    func controller(output: PoolMainOutputSpy = PoolMainOutputSpy()) -> StakingPoolMainViewController {
        let view = StakingPoolMainViewController(output: output, localizationManager: nil)
        view.loadViewIfNeeded()
        return view
    }

    func chainAsset() -> ChainAsset {
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "pool-screen-fixture",
            parentId: nil,
            paraId: nil,
            name: "Pool",
            xcm: nil,
            nodes: [],
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        return ChainAsset(
            chain: chain,
            asset: ChainModelGenerator.generateAssetWithId("0", symbol: "DOT", assetPresicion: 2)
        )
    }

    func nomination() -> LocalizableResource<NominationViewModelProtocol> {
        LocalizableResource { locale in
            NominationViewModel(
                totalStakedAmount: "stake-\(locale.identifier)",
                totalStakedPrice: "$30",
                totalRewardAmount: "2 DOT",
                totalRewardPrice: "$6",
                status: .active(era: 5),
                hasPrice: true,
                redeemableViewModel: nil,
                unstakingViewModel: nil,
                rewardViewTitle: "Rewards"
            )
        }
    }

    func labels(_ view: UIView) -> [String] {
        view.subviews.flatMap { (($0 as? UILabel)?.text).map { [$0] } ?? labels($0) }
    }
}

private final class PoolMainOutputSpy: StakingPoolMainViewOutput {
    var actions: [String] = []
    var amounts: [Decimal] = []
    var percentages: [Float] = []
    var expansions: [Bool] = []
    func didLoad(view _: StakingPoolMainViewInput) {
        actions.append("load")
    }

    func didTapSelectAsset() {
        actions.append("asset")
    }

    func didTapStartStaking() {
        actions.append("start")
    }

    func didTapAccountSelection() {
        actions.append("account")
    }

    func performRewardInfoAction() {
        actions.append("rewardInfo")
    }

    func updateAmount(_ newValue: Decimal) {
        amounts.append(newValue)
    }

    func selectAmountPercentage(_ percentage: Float) {
        percentages.append(percentage)
    }

    func networkInfoViewDidChangeExpansion(isExpanded: Bool) {
        expansions.append(isExpanded)
    }

    func didTapStakeInfoView() {
        actions.append("stakeInfo")
    }

    func didTapStatusView() {
        actions.append("status")
    }
}
