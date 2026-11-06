import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class StakingAmountScreenFixture {
    let screen = StakingAmountViewController(nibName: "StakingAmountViewController", bundle: Bundle(for: StakingAmountViewController.self))
    let output = StakingAmountScreenOutput()
    let wallet = PoolInfoFixture.wallet(Data(repeating: 1, count: 32))
    let asset = SendPresenterFixture.chainAsset(chainId: "amount-screen", symbol: "UNIT", precision: 2)
    let locale = Locale(identifier: "en_US")

    init() throws {
        screen.uiFactory = UIFactory()
        screen.presenter = output
        screen.localizationManager = try XCTUnwrap(LocalizationManager(localization: "en"))
        screen.loadViewIfNeeded()
        screen.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        screen.view.layoutIfNeeded()
    }

    func descendants<T: UIView>(_: T.Type) -> [T] {
        func visit(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap(visit)
        }
        return visit(screen.view).compactMap { $0 as? T }
    }

    func control<T: UIControl>(_ type: T.Type, action: String, event: UIControl.Event = .touchUpInside) throws -> T {
        try XCTUnwrap(descendants(type).first {
            ($0.actions(forTarget: screen, forControlEvent: event) ?? []).contains(action)
        })
    }

    func input() throws -> AmountInputView {
        try XCTUnwrap(descendants(AmountInputView.self).first)
    }

    func button() throws -> TriangularedButton {
        try control(TriangularedButton.self, action: "actionProceed")
    }

    func restake() throws -> RewardSelectionView {
        try control(RewardSelectionView.self, action: "actionRestake", event: .touchDown)
    }

    func payout() throws -> RewardSelectionView {
        try control(RewardSelectionView.self, action: "actionPayout", event: .touchDown)
    }

    @discardableResult
    func amount(_ value: Decimal) -> IAmountInputViewModel {
        let factory = BalanceViewModelFactory(targetAssetInfo: asset.assetDisplayInfo, selectedMetaAccount: wallet)
        let resource = factory.createBalanceInputViewModel(value)
        let model = resource.value(for: locale)
        screen.didReceiveInput(viewModel: LocalizableResource { _ in model })
        return model
    }

    func reward(payout: Bool = false, known: Bool = true, restakeAvailable: Bool = true) -> LocalizableResource<RewardDestinationViewModelProtocol> {
        let returns = known ? DestinationReturnViewModel(
            restakeAmount: "12 UNIT",
            restakePercentage: "12%",
            restakePrice: "$12",
            payoutAmount: "10 UNIT",
            payoutPercentage: "10%",
            payoutPrice: "$10",
            restakeAvailable: restakeAvailable
        ) : nil
        let model = RewardDestinationViewModel(
            rewardViewModel: returns,
            type: payout ? .payout(icon: nil, title: "Bob", address: "local-payout-account") : .restake
        )
        return LocalizableResource { _ in model }
    }

    func bind(ready: Bool = true, reward: LocalizableResource<RewardDestinationViewModelProtocol>? = nil) {
        screen.didReceive(viewModel: StakingAmountMainViewModel(
            assetViewModel: nil,
            rewardDestinationViewModel: reward,
            feeViewModel: nil,
            inputViewModel: nil,
            continueAvailable: ready
        ))
    }
}

final class StakingAmountScreenOutput: StakingAmountPresenterProtocol {
    var events: [String] = []
    var amounts: [Decimal] = []
    var percentages: [Float] = []
    func setup() {
        events.append("setup")
    }

    func selectRestakeDestination() {
        events.append("restake")
    }

    func selectPayoutDestination() {
        events.append("payout")
    }

    func selectAmountPercentage(_ percentage: Float) {
        percentages.append(percentage)
    }

    func selectPayoutAccount() {
        events.append("account")
    }

    func updateAmount(_ newValue: Decimal) {
        amounts.append(newValue)
    }

    func selectLearnMore() {
        events.append("learn")
    }

    func proceed() {
        events.append("proceed")
    }

    func close() {
        events.append("close")
    }
}
