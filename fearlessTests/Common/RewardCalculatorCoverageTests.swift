import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class RewardCalculatorCoverageTests: XCTestCase {
    func testRewardsRecoverWhenLoadingStartsBeforeFirstLayout() {
        let view = StakingRewardCalculatorView()
        view.bind(viewModel: estimate(loaded: false))
        view.bind(viewModel: estimate())
        let rewards = labels(view).filter { ["1 DOT", "12 DOT", "$3", "$36"].contains($0.text ?? "") }
        XCTAssertEqual(rewards.count, 4)
        XCTAssertTrue(rewards.allSatisfy { $0.alpha == 1 })
    }

    func testLoadedRewardsShowBothPeriodsAndAmounts() {
        let view = StakingRewardCalculatorView()
        view.bind(viewModel: estimate())
        for value in ["1 DOT", "12 DOT", "$3", "$36"] {
            XCTAssertTrue(labels(view).contains { $0.text == value })
        }
        XCTAssertTrue(view.subviews.compactMap { $0 as? UIButton }.allSatisfy { !$0.isHidden })
    }

    func testLoadingAfterLayoutThenRecoveryRestoresVisibleRewards() {
        let view = StakingRewardCalculatorView(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        view.layoutIfNeeded()
        view.bind(viewModel: estimate(loaded: false))
        view.didAppearSkeleton()
        view.frame.size.width = 360
        view.layoutIfNeeded()
        view.didUpdateSkeletonLayout()
        view.didDisappearSkeleton()
        view.bind(viewModel: estimate())
        XCTAssertTrue(labels(view).filter { $0.text == "1 DOT" }.allSatisfy { $0.alpha == 1 })
    }

    func testInputRejectsInvalidTextAndReportsAcceptedAmount() throws {
        let view = StakingRewardCalculatorView()
        let spy = RewardCalculatorSpy()
        view.delegate = spy
        view.bind(viewModel: estimate(amount: 1))
        let field = try XCTUnwrap(descendants(view).compactMap { $0 as? UITextField }.first)
        XCTAssertFalse(view.textField(
            field,
            shouldChangeCharactersIn: NSRange(location: 0, length: 1),
            replacementString: "abc"
        ))
        XCTAssertFalse(view.textField(
            field,
            shouldChangeCharactersIn: NSRange(location: 0, length: 1),
            replacementString: "2.25"
        ))
        XCTAssertEqual(spy.amounts.last, 2.25)
        XCTAssertEqual(field.text, "2.25")
    }

    func testRebindingReplacesInputObserverWithoutDuplicateCallbacks() throws {
        let view = StakingRewardCalculatorView()
        let spy = RewardCalculatorSpy()
        view.delegate = spy
        view.bind(viewModel: estimate(amount: 1))
        view.bind(viewModel: estimate(amount: 2))
        let field = try XCTUnwrap(descendants(view).compactMap { $0 as? UITextField }.first)
        XCTAssertFalse(view.textField(
            field,
            shouldChangeCharactersIn: NSRange(location: 0, length: 1),
            replacementString: "3"
        ))
        XCTAssertEqual(spy.amounts, [3])
        XCTAssertEqual(field.text, "3")
    }

    func testLocaleReformatsInputAndReevaluatesRewardValues() throws {
        let view = StakingRewardCalculatorView()
        view.bind(viewModel: estimate(amount: 1.5))
        view.locale = Locale(identifier: "de")
        let field = try XCTUnwrap(descendants(view).compactMap { $0 as? UITextField }.first)
        XCTAssertEqual(field.text, "1,5")
        XCTAssertTrue(labels(view).contains { $0.text == "1 DOT" })
    }

    func testInfoAndPercentageActionsReachDelegate() throws {
        let view = StakingRewardCalculatorView()
        let spy = RewardCalculatorSpy()
        view.delegate = spy
        view.bind(viewModel: estimate())
        let button = try XCTUnwrap(view.subviews.compactMap { $0 as? UIButton }.first)
        button.sendActions(for: .touchUpInside)
        view.didSelect(on: AmountInputAccessoryView(), percentage: 0.5)
        view.didSelectDone(on: AmountInputAccessoryView())
        XCTAssertEqual(spy.infoRequests, 1)
        XCTAssertEqual(spy.percentages, [0.5])
    }

    func testNoModelRejectsEditingWithoutSendingAmounts() {
        let view = StakingRewardCalculatorView()
        let spy = RewardCalculatorSpy()
        view.delegate = spy
        view.amountInputDidChange()
        XCTAssertFalse(view.textField(
            UITextField(),
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "1"
        ))
        XCTAssertTrue(spy.amounts.isEmpty)
    }
}

private extension RewardCalculatorCoverageTests {
    func estimate(loaded: Bool = true, amount: Decimal? = 1) -> StakingEstimationViewModel {
        let asset = ChainModelGenerator.generateAssetWithId("0", symbol: "DOT", assetPresicion: 2)
        let chainAsset = ChainAsset(chain: ChainModelGenerator.generate(count: 1)[0], asset: asset)
        let rewards = LocalizableResource<PeriodRewardViewModel> { _ in
            PeriodRewardViewModel(
                monthlyReward: RewardViewModel(amount: "1 DOT", price: "$3", increase: "1%"),
                yearlyReward: RewardViewModel(amount: "12 DOT", price: "$36", increase: "12%")
            )
        }
        return StakingEstimationViewModel(
            assetBalance: LocalizableResource { _ in
                AssetBalanceViewModel(
                    symbol: "DOT",
                    balance: "100 DOT",
                    fiatBalance: nil,
                    price: nil,
                    iconViewModel: nil,
                    selectable: false
                )
            },
            rewardViewModel: loaded ? rewards : nil,
            assetInfo: chainAsset.assetDisplayInfo,
            inputLimit: 100,
            amount: amount
        )
    }

    func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    func labels(_ view: UIView) -> [UILabel] {
        descendants(view).compactMap { $0 as? UILabel }
    }
}

private final class RewardCalculatorSpy: RewardCalculatorViewDelegate {
    var amounts: [Decimal?] = []
    var percentages: [Float] = []
    var infoRequests = 0
    func rewardCalculatorView(_: StakingRewardCalculatorView, didChange amount: Decimal?) {
        amounts.append(amount)
    }

    func rewardCalculatorView(_: StakingRewardCalculatorView, didSelect percentage: Float) {
        percentages.append(percentage)
    }

    func rewardCalculatorDidRequestInfo(_: StakingRewardCalculatorView) {
        infoRequests += 1
    }
}
