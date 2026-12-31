import Foundation
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class ValidatorInfoPresenterFixture {
    let data = ValidatorInfoFactoryFixture()
    let asset = SendPresenterFixture.chainAsset(chainId: "validator-presenter", symbol: "TST", precision: 2)
    let state = ValidatorInfoRelaychainViewModelState()
    let input = ValidatorInfoPresenterInputProbe()
    let router = ValidatorInfoPresenterRouterProbe()
    let view = ValidatorInfoPresenterViewProbe()
    let presenter: ValidatorInfoPresenter

    init() throws {
        presenter = try ValidatorInfoPresenter(
            interactor: input, wireframe: router, viewModelFactory: data.factory(.relay),
            viewModelState: state, chainAsset: asset, wallet: AccountGenerator.generateMetaAccount(),
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        presenter.view = view
        input.onSetup = { [weak state] in state?.didStartLoading() }
    }

    deinit { state.setStateListener(nil) }

    func load(_ validator: SelectedValidatorInfo? = nil) {
        presenter.setup()
        state.didReceiveValidatorInfo(validator ?? data.validator())
    }
}

final class ValidatorInfoPresenterInputProbe: ValidatorInfoInteractorInputProtocol {
    var setups = 0
    var reloads = 0
    var onSetup: (() -> Void)?
    func setup() {
        setups += 1; onSetup?()
    }

    func reload() {
        reloads += 1
    }
}

final class ValidatorInfoPresenterViewProbe: ValidatorInfoViewProtocol {
    let controller = UIViewController()
    var isSetup = true
    var states: [ValidatorInfoState] = []
    var labels: [String] {
        states.map {
            switch $0 {
            case .empty: return "empty"
            case .loading: return "loading"
            case .error: return "error"
            case .validatorInfo: return "value"
            }
        }
    }

    func didRecieve(state: ValidatorInfoState) {
        states.append(state)
    }

    func applyLocalization() {}
}

final class ValidatorInfoPresenterRouterProbe: ValidatorInfoWireframeProtocol {
    var urls: [URL] = []
    var emails: [SocialMessage] = []
    var canSendEmail = true
    var alerts: [(String?, String)] = []
    var infos: [String?] = []
    struct AccountOptions { let address: String; let chain: ChainModel; let locale: Locale }
    var accounts: [AccountOptions] = []
    var amounts: [[LocalizableResource<StakingAmountViewModel>]] = []
    var errors: [Error] = []

    func showWeb(url: URL, from _: ControllerBackedProtocol, style _: WebPresentableStyle) {
        urls.append(url)
    }

    func writeEmail(
        with message: SocialMessage, from _: ControllerBackedProtocol,
        completionHandler _: EmailComposerCompletion?
    ) -> Bool {
        emails.append(message)
        return canSendEmail
    }

    func presentAccountOptions(
        from _: ControllerBackedProtocol, address: String, chain: ChainModel,
        locale: Locale, exportClosure _: (() -> Void)?
    ) {
        accounts.append(AccountOptions(address: address, chain: chain, locale: locale))
    }

    func showStakingAmounts(from _: ValidatorInfoViewProtocol?, items: [LocalizableResource<StakingAmountViewModel>]) {
        amounts.append(items)
    }

    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alerts.append((viewModel.message, viewModel.title))
    }

    func present(
        message: String?, title: String, closeAction _: String?, from _: ControllerBackedProtocol?,
        actions _: [SheetAlertPresentableAction]
    ) {
        alerts.append((message, title))
    }

    func presentInfo(message: String?, title _: String, from _: ControllerBackedProtocol?) {
        infos.append(message)
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error)
        return true
    }
}
