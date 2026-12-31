@testable import fearless
import SoraFoundation
import UIKit
import XCTest

final class StakingSetupScreenPresenter: StakingAmountPresenterProtocol {
    var actions: [String] = []
    var amounts: [Decimal] = []
    var percentages: [Float] = []
    func setup() { actions.append("setup") }
    func selectRestakeDestination() { actions.append("restake") }
    func selectPayoutDestination() { actions.append("payout") }
    func selectAmountPercentage(_ percentage: Float) { percentages.append(percentage) }
    func selectPayoutAccount() { actions.append("account") }
    func updateAmount(_ newValue: Decimal) { amounts.append(newValue) }
    func selectLearnMore() { actions.append("learn") }
    func proceed() { actions.append("proceed") }
    func close() { actions.append("close") }
}

final class StakingSetupScreenFixture {
    let controller = StakingAmountViewController(nib: R.nib.stakingAmountViewController)
    let presenter = StakingSetupScreenPresenter()
    let input: AmountInputView
    let action: TriangularedButton
    let restake: RewardSelectionView
    let payout: RewardSelectionView
    let stack: UIStackView
    let locale: LocalizationManager
    init() throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        controller.presenter = presenter
        controller.uiFactory = UIFactory()
        controller.localizationManager = locale
        controller.loadViewIfNeeded()
        input = try XCTUnwrap(controller.value(forKey: "amountInputView") as? AmountInputView)
        action = try XCTUnwrap(controller.value(forKey: "actionButton") as? TriangularedButton)
        restake = try XCTUnwrap(controller.value(forKey: "restakeView") as? RewardSelectionView)
        payout = try XCTUnwrap(controller.value(forKey: "payoutView") as? RewardSelectionView)
        stack = try XCTUnwrap(controller.value(forKey: "stackView") as? UIStackView)
    }

    func outlet<T>(_ key: String, as _: T.Type = T.self) throws -> T {
        try XCTUnwrap(controller.value(forKey: key) as? T)
    }

    func amount(_ value: Decimal) -> AmountInputViewModel {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en")
        formatter.maximumFractionDigits = 2
        return AmountInputViewModel(
            symbol: "DOT",
            amount: value,
            formatter: formatter,
            inputLocale: Locale(identifier: "en"),
            precision: 2
        )
    }

    func state(
        amount: AmountInputViewModel?, available: Bool = true,
        destination: LocalizableResource<RewardDestinationViewModelProtocol>? = nil,
        fee: LocalizableResource<BalanceViewModelProtocol>? = nil
    ) -> StakingAmountMainViewModel {
        StakingAmountMainViewModel(
            assetViewModel: nil,
            rewardDestinationViewModel: destination,
            feeViewModel: fee,
            inputViewModel: amount.map { model in LocalizableResource { _ in model } },
            continueAvailable: available
        )
    }

    func destination(
        payout: Bool, reward: Bool = true, restakeAvailable: Bool = true
    ) -> LocalizableResource<RewardDestinationViewModelProtocol> {
        LocalizableResource { locale in
            let values = reward ? DestinationReturnViewModel(
                restakeAmount: "restake-\(locale.identifier)", restakePercentage: "12%", restakePrice: "$12",
                payoutAmount: "payout-\(locale.identifier)", payoutPercentage: "10%", payoutPrice: "$10",
                restakeAvailable: restakeAvailable
            ) : nil
            return RewardDestinationViewModel(
                rewardViewModel: values,
                type: payout ? .payout(icon: nil, title: "account-\(locale.identifier)", address: "address") : .restake
            )
        }
    }

    func labels(_ view: UIView? = nil) -> [String] {
        (view ?? controller.view).subviews.flatMap { (($0 as? UILabel)?.text).map { [$0] } ?? labels($0) }
    }
}
