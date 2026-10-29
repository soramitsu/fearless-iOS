import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class ValidatorInfoControllerFixture {
    let presenter = ValidatorInfoControllerProbe()
    let view: ValidatorInfoViewController

    init(language: String = "en", initialState: ValidatorInfoState? = nil) throws {
        let controller = try ValidatorInfoViewController(
            presenter: presenter,
            localizationManager: XCTUnwrap(LocalizationManager(localization: language))
        )
        view = controller
        presenter.onSetup = { [weak controller] in
            if let initialState = initialState {
                controller?.didRecieve(state: initialState)
            }
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.layoutIfNeeded()
    }

    var labels: [String] {
        Self.labels(in: view.rootView.stackView)
    }

    var indicators: [UIView] {
        view.view.subviews.filter {
            $0.accessibilityIdentifier == LoadableViewProtocolConstants.activityIndicatorIdentifier
        }
    }

    func show(_ model: ValidatorInfoViewModel = ValidatorInfoControllerFixture.model()) {
        UIView.performWithoutAnimation { view.didRecieve(state: .validatorInfo(model)) }
        view.view.layoutIfNeeded()
    }

    func change(_ state: ValidatorInfoState) {
        UIView.performWithoutAnimation { view.didRecieve(state: state) }
    }

    func control(containing text: String) throws -> UIControl {
        try XCTUnwrap(view.rootView.stackView.arrangedSubviews.compactMap { $0 as? UIControl }
            .first { Self.labels(in: $0).contains(text) })
    }

    static func labels(in view: UIView) -> [String] {
        (view as? UILabel).flatMap(\.text).map { [$0] } ?? view.subviews.flatMap { labels(in: $0) }
    }

    static func model(
        status: ValidatorInfoViewModel.StakingStatus = ValidatorInfoControllerFixture.relay(),
        identity: [ValidatorInfoViewModel.IdentityItem]? = nil,
        title: String = "Validator Alice"
    ) -> ValidatorInfoViewModel {
        ValidatorInfoViewModel(
            account: AccountInfoViewModel(title: "Account", address: "5Alice", name: "Alice", icon: nil),
            staking: .init(status: status, slashed: false), identity: identity, title: title
        )
    }

    static func relay(minimum: Bool = true) -> ValidatorInfoViewModel.StakingStatus {
        .elected(exposure: .init(
            nominators: "12 / 256", myNomination: nil,
            totalStake: BalanceViewModel(amount: "123.000 DOT", price: "$456.00"),
            estimatedReward: "14.25%", oversubscribed: false, comission: "3.75%",
            minStakeToGetRewards: minimum ? BalanceViewModel(amount: "5 DOT", price: "$18.50") : nil
        ))
    }

    static func parachain() -> ValidatorInfoViewModel.StakingStatus {
        .electedParachain(exposure: .init(
            delegations: "7 / 300", totalStake: BalanceViewModel(amount: "900.000 GLMR", price: "$270.00"),
            estimatedReward: "8.125%", minimumBond: "2 GLMR", selfBonded: "100 GLMR",
            effectiveAmountBonded: "800 GLMR", oversubscribed: false
        ))
    }

    static func link(_ text: String, tag: ValidatorInfoViewModel.IdentityTag = .web)
        -> ValidatorInfoViewModel.IdentityItem {
        .init(title: "Identity link", value: .link(text, tag: tag))
    }
}

final class ValidatorInfoControllerProbe: ValidatorInfoPresenterProtocol {
    var onSetup: (() -> Void)?
    var setups = 0
    var reloads = 0
    var accounts = 0
    var totalStakes = 0
    var minimumStakes = 0
    var identities: [ValidatorInfoViewModel.IdentityItemValue] = []
    func setup() {
        setups += 1; onSetup?()
    }

    func reload() {
        reloads += 1
    }

    func presentAccountOptions() {
        accounts += 1
    }

    func presentTotalStake() {
        totalStakes += 1
    }

    func presentMinStake() {
        minimumStakes += 1
    }

    func presentIdentityItem(_ value: ValidatorInfoViewModel.IdentityItemValue) {
        identities.append(value)
    }
}
