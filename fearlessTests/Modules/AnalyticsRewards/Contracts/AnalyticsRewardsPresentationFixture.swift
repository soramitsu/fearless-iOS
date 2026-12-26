import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class AnalyticsRewardsPresentationFixture {
    let data: AnalyticsRewardsFlowFixture
    let input = AnalyticsRewardsPresentationInput()
    let router = AnalyticsRewardsPresentationRouter()
    let view = AnalyticsRewardsPresentationView()
    var presenter: AnalyticsRewardsPresenter!

    init(_ flow: AnalyticsRewardsFlowFixture.Flow = .relaychain, nominator: Bool = true) throws {
        data = AnalyticsRewardsFlowFixture(flow)
        let locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        presenter = AnalyticsRewardsPresenter(
            interactor: input, wireframe: router, viewModelFactory: data.flowFactory,
            viewModelState: data.state, localizationManager: locale,
            accountIsNominator: nominator, chainAsset: data.chainAsset, wallet: data.wallet
        )
        view.localizationManager = locale
        presenter.view = view
    }

    func stash(_ address: String? = "reviewed-stash") {
        (data.state as? AnalyticsRewardsRelaychainViewModelState)?.didReceiveStashItem(
            address.map { StashItem(stash: $0, controller: "reviewed-controller") }
        )
    }

    func load() {
        presenter.setup()
        data.receive([data.reward("reward", amount: 125)])
    }

    func detach() {
        data.state.setStateListener(nil)
        presenter.view = nil
    }
}

final class AnalyticsRewardsPresentationInput: AnalyticsRewardsInteractorInputProtocol {
    var setups = 0
    var addresses: [String] = []
    func setup() {
        setups += 1
    }

    func fetchRewards(address: String) {
        addresses.append(address)
    }
}

final class AnalyticsRewardsPresentationView: UIViewController, AnalyticsRewardsViewProtocol, Localizable {
    var states: [AnalyticsViewState<AnalyticsRewardsViewModel>] = []
    var localizedTitle: LocalizableResource<String> {
        LocalizableResource { _ in "Rewards" }
    }

    func reload(viewState: AnalyticsViewState<AnalyticsRewardsViewModel>) {
        states.append(viewState)
    }

    func applyLocalization() {}
}

final class AnalyticsRewardsPresentationRouter: AnalyticsRewardsWireframeProtocol {
    struct Route {
        let kind: String
        let address: String?
        let reward: AnalyticsRewardDetailsModel?
        weak var view: ControllerBackedProtocol?
        let wallet: fearless.MetaAccountModel
        let asset: ChainAsset
    }

    var routes: [Route] = []
    func showRewardDetails(_ rewardModel: AnalyticsRewardDetailsModel, from view: ControllerBackedProtocol?, wallet: fearless.MetaAccountModel, chainAsset: ChainAsset) {
        routes.append(Route(kind: "details", address: nil, reward: rewardModel, view: view, wallet: wallet, asset: chainAsset))
    }

    func showRewardPayoutsForNominator(from view: ControllerBackedProtocol?, stashAddress: String, chainAsset: ChainAsset, wallet: fearless.MetaAccountModel) {
        routes.append(Route(kind: "nominator", address: stashAddress, reward: nil, view: view, wallet: wallet, asset: chainAsset))
    }

    func showRewardPayoutsForValidator(from view: ControllerBackedProtocol?, stashAddress: String, chainAsset: ChainAsset, wallet: fearless.MetaAccountModel) {
        routes.append(Route(kind: "validator", address: stashAddress, reward: nil, view: view, wallet: wallet, asset: chainAsset))
    }
}
