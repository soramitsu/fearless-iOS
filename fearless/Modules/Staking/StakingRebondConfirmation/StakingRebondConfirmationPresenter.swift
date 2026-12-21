import Foundation
import BigInt
import SSFModels

final class StakingRebondConfirmationPresenter {
    weak var view: StakingRebondConfirmationViewProtocol?
    let wireframe: StakingRebondConfirmationWireframeProtocol
    let interactor: StakingRebondConfirmationInteractorInputProtocol

    let confirmViewModelFactory: StakingRebondConfirmationViewModelFactoryProtocol
    let dataValidatingFactory: StakingDataValidatingFactoryProtocol
    let viewModelState: StakingRebondConfirmationViewModelState
    let chainAsset: ChainAsset
    let logger: LoggerProtocol?
    private let wallet: MetaAccountModel

    private let submissionAuthorizer: SubmissionAuthorizing
    private var validationAttempt = UUID()

    private enum SubmissionState {
        case idle
        case authorizing
        case submitting
        case closed
    }

    private var submissionState: SubmissionState = .idle
    private weak var submittingView: StakingRebondConfirmationViewProtocol?

    private var priceData: PriceData? {
        chainAsset.asset.getPrice(for: wallet.selectedCurrency)
    }

    init(
        interactor: StakingRebondConfirmationInteractorInputProtocol,
        wireframe: StakingRebondConfirmationWireframeProtocol,
        confirmViewModelFactory: StakingRebondConfirmationViewModelFactoryProtocol,
        dataValidatingFactory: StakingDataValidatingFactoryProtocol,
        chainAsset: ChainAsset,
        viewModelState: StakingRebondConfirmationViewModelState,
        wallet: MetaAccountModel,
        logger: LoggerProtocol? = nil,
        submissionAuthorizer: SubmissionAuthorizing = SubmissionAuthorizer()
    ) {
        self.submissionAuthorizer = submissionAuthorizer
        self.interactor = interactor
        self.wireframe = wireframe
        self.confirmViewModelFactory = confirmViewModelFactory
        self.dataValidatingFactory = dataValidatingFactory
        self.chainAsset = chainAsset
        self.viewModelState = viewModelState
        self.wallet = wallet
        self.logger = logger
    }

    func refreshFeeIfNeeded() {
        interactor.estimateFee(
            builderClosure: viewModelState.builderClosure,
            reuseIdentifier: viewModelState.reuseIdentifier
        )
    }
}

extension StakingRebondConfirmationPresenter: StakingRebondConfirmationPresenterProtocol {
    func setup() {
        viewModelState.setStateListener(self)

        provideConfirmationViewModel()
        provideAssetViewModel()
        provideFeeViewModel()

        interactor.setup()

        refreshFeeIfNeeded()
    }

    func confirm() {
        guard let view = view, submissionState == .idle else { return }
        let attempt = UUID()
        validationAttempt = attempt
        let locale = view.localizationManager?.selectedLocale ?? Locale.current
        DataValidationRunner(validators: viewModelState.dataValidators(locale: locale)).runValidation { [weak self, weak view] in
            guard let self, let view, self.view === view, self.validationAttempt == attempt,
                  self.submissionState == .idle, let builder = self.viewModelState.builderClosure else { return }
            let reviewedValue = self.viewModelState.reuseIdentifier
            self.submissionState = .authorizing
            self.submissionAuthorizer.authorizeSubmission(from: view) { [weak self, weak view] granted in
                guard let self, self.validationAttempt == attempt, self.submissionState == .authorizing else { return }
                self.submissionState = .idle
                guard granted, let view, self.view === view, self.viewModelState.reuseIdentifier == reviewedValue else { return }
                self.submissionState = .submitting
                self.submittingView = view
                view.didStartLoading()
                guard self.submissionState == .submitting, self.validationAttempt == attempt else { return }
                guard self.view === view else {
                    self.submissionState = .idle
                    self.submittingView = nil
                    return
                }
                FWTransferEvents.report(.authorised, to: view)
                self.interactor.submit(builderClosure: builder)
            }
        }
    }

    func selectAccount() {
        guard let view = view, let address = viewModelState.selectableAccountAddress else { return }

        let locale = view.localizationManager?.selectedLocale ?? Locale.current
        wireframe.presentAccountOptions(from: view, address: address, chain: chainAsset.chain, locale: locale)
    }
}

extension StakingRebondConfirmationPresenter: StakingRebondConfirmationInteractorOutputProtocol {
    func didSubmitRebonding(result: Result<String, Error>) {
        guard submissionState == .submitting else { return }
        let originalView = submittingView
        submittingView = nil
        guard let view = view, originalView === view else {
            submissionState = .closed
            return
        }
        switch result {
        case .success:
            submissionState = .closed
        case let .failure(error):
            // An unknown outcome ends the screen; a held or refused operation may be tried again.
            submissionState = FWTransferEvents.failure(error) == .outcomeUnknown ? .closed : .idle
        }
        let attempt = validationAttempt
        let completedState = submissionState
        view.didStopLoading()
        guard self.view === view, validationAttempt == attempt, submissionState == completedState else { return }
        FWTransferEvents.report(FWTransferEvents.extrinsic(result), to: view)

        switch result {
        case let .success(hash):
            PendingSendReceipts.seenBriefly(hash: hash, over: view)
            wireframe.complete(from: view)
        case let .failure(error):
            let locale = view.localizationManager?.selectedLocale
            if !wireframe.presentPendingSend(error, from: view, locale: locale) {
                wireframe.presentExtrinsicFailed(from: view, locale: locale)
            }
        }
    }
}

extension StakingRebondConfirmationPresenter: StakingRebondConfirmationModelStateListener {
    func provideFeeViewModel() {
        let viewModel = confirmViewModelFactory.createFeeViewModel(viewModelState: viewModelState, priceData: priceData)
        view?.didReceiveFee(viewModel: viewModel)
    }

    func provideAssetViewModel() {
        if let viewModel = confirmViewModelFactory.createAssetBalanceViewModel(
            viewModelState: viewModelState,
            priceData: priceData
        ) {
            view?.didReceiveAsset(viewModel: viewModel)
        }
    }

    func provideConfirmationViewModel() {
        if let viewModel = confirmViewModelFactory.createViewModel(viewModelState: viewModelState) {
            view?.didReceiveConfirmation(viewModel: viewModel)
        }
    }

    func feeParametersDidChanged() {
        interactor.estimateFee(
            builderClosure: viewModelState.builderClosure,
            reuseIdentifier: viewModelState.reuseIdentifier
        )
    }
}
