import Foundation
import SoraFoundation

final class PolkaswapSwapConfirmationPresenter {
    // MARK: Private properties

    private weak var view: PolkaswapSwapConfirmationViewInput?
    private let router: PolkaswapSwapConfirmationRouterInput
    private let interactor: PolkaswapSwapConfirmationInteractorInput

    private var params: PolkaswapPreviewParams
    private var isConfirming = false
    private var deferredQuote: PolkaswapPreviewParams?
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

    private func resumeQuotes() {
        isConfirming = false
        if let deferredQuote {
            self.deferredQuote = nil
            updateModule(with: deferredQuote)
        }
    }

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
        guard !isConfirming else { return }
        guard MultiChainFeaturePolicy.current.polkaswapMutationsEnabled else {
            let disabled = PolkaswapDiagnostic(.disabled, dex: params.polkaswapDexForRoute.code)
                .toErrorContent(for: selectedLocale)
            router.presentInfo(message: disabled.message, title: disabled.title, from: view)
            return
        }

        // Block refreshes must not replace the quote being approved behind the PIN screen.
        isConfirming = true
        submissionAuthorizer.authorizeSubmission(from: view) { [weak self] granted in
            guard let self else { return }
            guard granted, let view else {
                resumeQuotes()
                return
            }
            view.didStartLoading()
            FWTransferEvents.report(.authorised, to: view)
            interactor.submit()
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
            let reviewedDex = params.polkaswapDexForRoute.code
            if FWTransferEvents.failure(error) != .outcomeUnknown {
                resumeQuotes()
            }
            router.presentPolkaswapFailure(
                error, from: view, locale: selectedLocale, dex: reviewedDex, leave: leave
            )
        }
    }
}

// MARK: - Localizable

extension PolkaswapSwapConfirmationPresenter: Localizable {
    func applyLocalization() {}
}

extension PolkaswapSwapConfirmationPresenter: PolkaswapSwapConfirmationModuleInput {
    func updateModule(with params: PolkaswapPreviewParams) {
        guard !isConfirming else {
            deferredQuote = params
            return
        }
        self.params = params
        interactor.update(params: params)
        provideViewModel()
    }
}
