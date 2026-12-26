import Foundation
import BigInt
import SSFModels

final class StakingRedeemConfirmationPresenter {
    weak var view: StakingRedeemConfirmationViewProtocol?
    let wireframe: StakingRedeemConfirmationWireframeProtocol
    let interactor: StakingRedeemConfirmationInteractorInputProtocol

    let confirmViewModelFactory: StakingRedeemConfirmationViewModelFactoryProtocol
    let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    let viewModelState: StakingRedeemConfirmationViewModelState
    let dataValidatingFactory: StakingDataValidatingFactoryProtocol
    let chainAsset: ChainAsset
    let wallet: MetaAccountModel
    let logger: LoggerProtocol?

    private let submissionAuthorizer: SubmissionAuthorizing
    private var validationAttempt = UUID()

    private enum SubmissionState {
        case idle
        case authorizing
        case submitting
        case closed
    }

    private var submissionState: SubmissionState = .idle
    private weak var submittingView: StakingRedeemConfirmationViewProtocol?

    var priceData: PriceData? {
        chainAsset.asset.getPrice(for: wallet.selectedCurrency)
    }

    init(
        interactor: StakingRedeemConfirmationInteractorInputProtocol,
        wireframe: StakingRedeemConfirmationWireframeProtocol,
        confirmViewModelFactory: StakingRedeemConfirmationViewModelFactoryProtocol,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        viewModelState: StakingRedeemConfirmationViewModelState,
        dataValidatingFactory: StakingDataValidatingFactoryProtocol,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        logger: LoggerProtocol? = nil,
        submissionAuthorizer: SubmissionAuthorizing = SubmissionAuthorizer()
    ) {
        self.submissionAuthorizer = submissionAuthorizer
        self.interactor = interactor
        self.wireframe = wireframe
        self.confirmViewModelFactory = confirmViewModelFactory
        self.balanceViewModelFactory = balanceViewModelFactory
        self.viewModelState = viewModelState
        self.dataValidatingFactory = dataValidatingFactory
        self.chainAsset = chainAsset
        self.wallet = wallet
        self.logger = logger
    }
}

extension StakingRedeemConfirmationPresenter: StakingRedeemConfirmationPresenterProtocol {
    func setup() {
        viewModelState.setStateListener(self)

        provideConfirmationViewModel()
        provideAssetViewModel()
        provideFeeViewModel()
        provideHintsViewModel()

        interactor.setup()

        refreshFeeIfNeeded()
    }

    func confirm() {
        guard let view = view, submissionState == .idle else { return }
        let attempt = UUID()
        validationAttempt = attempt
        let locale = view.localizationManager?.selectedLocale ?? Locale.current
        DataValidationRunner(validators: viewModelState.validators(using: locale)).runValidation { [weak self, weak view] in
            guard let self, let view, self.view === view, self.validationAttempt == attempt,
                  self.submissionState == .idle, let builder = self.viewModelState.builderClosure else { return }
            let reviewedValue = self.viewModelState.fee
            self.submissionState = .authorizing
            self.submissionAuthorizer.authorizeSubmission(from: view) { [weak self, weak view] granted in
                guard let self, self.validationAttempt == attempt, self.submissionState == .authorizing else { return }
                self.submissionState = .idle
                guard granted, let view, self.view === view, self.viewModelState.fee == reviewedValue else { return }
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
        guard let view = view, let address = viewModelState.address else { return }

        let locale = view.localizationManager?.selectedLocale ?? Locale.current
        wireframe.presentAccountOptions(from: view, address: address, chain: chainAsset.chain, locale: locale)
    }

    func didTapBackButton() {
        submissionState = .closed
        submittingView = nil
        wireframe.dismiss(view: view)
    }
}

extension StakingRedeemConfirmationPresenter: StakingRedeemConfirmationInteractorOutputProtocol {
    func didSubmitRedeeming(result: Result<String, Error>) {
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

extension StakingRedeemConfirmationPresenter: StakingRedeemConfirmationModelStateListener {
    func didReceiveError(error: Error) {
        logger?.error("StakingRedeemConfirmationPresenter didReceiveError: \(error)")
    }

    func provideFeeViewModel() {
        if let fee = viewModelState.fee {
            let feeViewModel = balanceViewModelFactory.balanceFromPrice(fee, priceData: priceData, usageCase: .detailsCrypto)
            view?.didReceiveFee(viewModel: feeViewModel)
        } else {
            view?.didReceiveFee(viewModel: nil)
        }
    }

    func provideAssetViewModel() {
        guard let viewModel = confirmViewModelFactory.buildAssetViewModel(
            viewModelState: viewModelState,
            priceData: priceData
        ) else {
            return
        }

        view?.didReceiveAsset(viewModel: viewModel)
    }

    func provideConfirmationViewModel() {
        guard let viewModel = confirmViewModelFactory.buildViewModel(viewModelState: viewModelState) else {
            return
        }

        view?.didReceiveConfirmation(viewModel: viewModel)
    }

    func provideHintsViewModel() {
        let viewModel = confirmViewModelFactory.buildHints()
        view?.didReceiveHints(viewModel: viewModel)
    }

    func refreshFeeIfNeeded() {
        interactor.estimateFee(
            builderClosure: viewModelState.builderClosure,
            reuseIdentifier: viewModelState.reuseIdentifier
        )
    }
}
