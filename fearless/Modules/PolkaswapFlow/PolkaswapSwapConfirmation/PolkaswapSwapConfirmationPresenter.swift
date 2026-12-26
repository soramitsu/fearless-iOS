import Foundation
import SoraFoundation

final class PolkaswapSwapConfirmationPresenter {
    // MARK: Private properties

    private weak var view: PolkaswapSwapConfirmationViewInput?
    private let router: PolkaswapSwapConfirmationRouterInput
    private let interactor: PolkaswapSwapConfirmationInteractorInput

    private var params: PolkaswapPreviewParams
    private let viewModelFactory: PolkaswapSwapConfirmationViewModelFactoryProtocol
    private let completeClosure: (() -> Void)?
    private let submissionAuthorizer: SubmissionAuthorizing

    // MARK: - Constructors

    init(
        params: PolkaswapPreviewParams,
        viewModelFactory: PolkaswapSwapConfirmationViewModelFactoryProtocol,
        interactor: PolkaswapSwapConfirmationInteractorInput,
        router: PolkaswapSwapConfirmationRouterInput,
        completeClosure: (() -> Void)?,
        localizationManager: LocalizationManagerProtocol,
        submissionAuthorizer: SubmissionAuthorizing = SubmissionAuthorizer()
    ) {
        self.params = params
        self.viewModelFactory = viewModelFactory
        self.interactor = interactor
        self.router = router
        self.completeClosure = completeClosure
        self.submissionAuthorizer = submissionAuthorizer
        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func provideViewModel() {
        let viewModel = viewModelFactory
            .createViewModel(with: params, locale: selectedLocale)
        view?.didReceive(viewModel: viewModel)
    }
}

// MARK: - PolkaswapSwapConfirmationViewOutput

extension PolkaswapSwapConfirmationPresenter: PolkaswapSwapConfirmationViewOutput {
    func didLoad(view: PolkaswapSwapConfirmationViewInput) {
        self.view = view
        interactor.setup(with: self)
        provideViewModel()
    }

    func didTapBackButton() {
        router.dismiss(view: view)
    }

    func didTapConfirmButton() {
        guard MultiChainFeaturePolicy.current.polkaswapMutationsEnabled else {
            router.presentInfo(
                message: "Swaps are temporarily disabled by the remote safety switch. No transaction was submitted.",
                title: "Polkaswap actions paused",
                from: view
            )
            return
        }

        submissionAuthorizer.performAuthorized(from: view) { [weak self] in
            self?.view?.didStartLoading()
            FWTransferEvents.report(.authorised, to: self?.view)
            self?.interactor.submit()
        }
    }
}

// MARK: - PolkaswapSwapConfirmationInteractorOutput

extension PolkaswapSwapConfirmationPresenter: PolkaswapSwapConfirmationInteractorOutput {
    func didReceive(extrinsicResult: SubmitExtrinsicResult) {
        view?.didStopLoading()
        FWTransferEvents.report(FWTransferEvents.extrinsic(extrinsicResult), to: view)

        switch extrinsicResult {
        case let .success(hash):
            router.complete(
                on: view,
                hashString: hash,
                chainAsset: params.soraChinAsset,
                completeClosure: completeClosure
            )
        case let .failure(error):
            guard let view = view else {
                return
            }

            // The quote was used: whatever became of the swap, the next one starts from a new quote.
            let leave = { [weak self] in
                guard let self else { return }
                completeClosure?()
                router.dismiss(view: self.view)
            }
            if router.presentPendingSend(error, from: view, locale: selectedLocale, leave: leave) {
                return
            }
            if !router.present(error: error, from: view, locale: selectedLocale) {
                router.presentExtrinsicFailed(from: view, locale: selectedLocale)
            }
        }
    }
}

// MARK: - Localizable

extension PolkaswapSwapConfirmationPresenter: Localizable {
    func applyLocalization() {}
}

extension PolkaswapSwapConfirmationPresenter: PolkaswapSwapConfirmationModuleInput {
    func updateModule(with params: PolkaswapPreviewParams) {
        self.params = params
        interactor.update(params: params)
        provideViewModel()
    }
}
