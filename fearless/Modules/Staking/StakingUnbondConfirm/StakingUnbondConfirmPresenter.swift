import Foundation
import BigInt
import SSFModels

final class StakingUnbondConfirmPresenter {
    weak var view: StakingUnbondConfirmViewProtocol?
    let wireframe: StakingUnbondConfirmWireframeProtocol
    let interactor: StakingUnbondConfirmInteractorInputProtocol

    let confirmViewModelFactory: StakingUnbondConfirmViewModelFactoryProtocol
    let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    let dataValidatingFactory: StakingDataValidatingFactoryProtocol
    let viewModelState: StakingUnbondConfirmViewModelState
    let chainAsset: ChainAsset
    let wallet: MetaAccountModel
    let logger: LoggerProtocol?
    private enum SubmissionState { case idle, authorizing, submitting, closed }
    private var submissionState: SubmissionState = .idle
    private var validationAttempt = UUID()
    private weak var submittingView: StakingUnbondConfirmViewProtocol?
    private let submissionAuthorizer: SubmissionAuthorizing

    private var priceData: PriceData? {
        chainAsset.asset.getPrice(for: wallet.selectedCurrency)
    }

    init(
        interactor: StakingUnbondConfirmInteractorInputProtocol,
        wireframe: StakingUnbondConfirmWireframeProtocol,
        confirmViewModelFactory: StakingUnbondConfirmViewModelFactoryProtocol,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        viewModelState: StakingUnbondConfirmViewModelState,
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

extension StakingUnbondConfirmPresenter: StakingUnbondConfirmPresenterProtocol {
    func didTapBackButton() {
        submissionState = .closed
        validationAttempt = UUID()
        submittingView = nil
        wireframe.dismiss(view: view)
    }

    func setup() {
        viewModelState.setStateListener(self)

        provideConfirmationViewModel()
        provideAssetViewModel()
        provideFeeViewModel()
        provideBondingDuration()

        interactor.setup()

        refreshFeeIfNeeded()
    }

    func confirm() {
        guard let view, submissionState == .idle else { return }
        let attempt = UUID()
        validationAttempt = attempt
        let locale = view.localizationManager?.selectedLocale ?? Locale.current
        DataValidationRunner(validators: viewModelState.validators(using: locale)).runValidation { [weak self, weak view] in
            guard let self, let view, self.view === view, self.validationAttempt == attempt,
                  self.submissionState == .idle, let builder = self.viewModelState.builderClosure else { return }
            let reviewedFee = self.viewModelState.fee
            let reviewedCall = self.viewModelState.reuseIdentifier
            let reviewedBonded = self.viewModelState.bonded
            self.submissionState = .authorizing
            self.submissionAuthorizer.authorizeSubmission(from: view) { [weak self, weak view] granted in
                guard let self, self.validationAttempt == attempt, self.submissionState == .authorizing else { return }
                self.submissionState = .idle
                guard granted, let view, self.view === view, self.viewModelState.fee == reviewedFee,
                      self.viewModelState.bonded == reviewedBonded, self.viewModelState.reuseIdentifier == reviewedCall else { return }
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
        guard let view = view, let address = viewModelState.accountAddress else { return }

        let locale = view.localizationManager?.selectedLocale ?? Locale.current
        wireframe.presentAccountOptions(from: view, address: address, chain: chainAsset.chain, locale: locale)
    }
}

extension StakingUnbondConfirmPresenter: StakingUnbondConfirmInteractorOutputProtocol {}

extension StakingUnbondConfirmPresenter: StakingUnbondConfirmModelStateListener {
    func didReceiveError(error: Error) {
        logger?.error("StakingUnbondConfirmPresenter didReceiveError: \(error)")
    }

    func didSubmitUnbonding(result: Result<String, Error>) {
        guard submissionState == .submitting else { return }
        let owner = submittingView
        submittingView = nil
        guard let view, view === owner else {
            submissionState = .closed
            return
        }
        switch result {
        case .success: submissionState = .closed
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
        case let .success(result):
            wireframe.complete(on: view, hash: result, chainAsset: chainAsset)
        case let .failure(error):
            let locale = view.localizationManager?.selectedLocale
            if !wireframe.presentPendingSend(error, from: view, locale: locale) {
                wireframe.presentExtrinsicFailed(from: view, locale: locale)
            }
        }
    }

    func provideFeeViewModel() {
        if let fee = viewModelState.fee {
            let feeViewModel = balanceViewModelFactory.balanceFromPrice(fee, priceData: priceData, usageCase: .detailsCrypto)
            view?.didReceiveFee(viewModel: feeViewModel)
        } else {
            view?.didReceiveFee(viewModel: nil)
        }
    }

    func provideBondingDuration() {
        guard let bondingDurationViewModel = confirmViewModelFactory
            .buildBondingDurationViewModel(viewModelState: viewModelState) else {
            return
        }

        view?.didReceiveBonding(duration: bondingDurationViewModel)
    }

    func provideAssetViewModel() {
        let viewModel = balanceViewModelFactory.createAssetBalanceViewModel(
            viewModelState.inputAmount,
            balance: viewModelState.bonded,
            priceData: priceData
        )

        view?.didReceiveAsset(viewModel: viewModel)
    }

    func provideConfirmationViewModel() {
        guard let viewModel = confirmViewModelFactory.buildViewModel(viewModelState: viewModelState) else {
            return
        }

        view?.didReceiveConfirmation(viewModel: viewModel)
    }

    func refreshFeeIfNeeded() {
        interactor.estimateFee(
            builderClosure: viewModelState.builderClosure,
            reuseIdentifier: viewModelState.reuseIdentifier
        )
    }

    func didReceiveFeeError() {
        interactor.estimateFee(
            builderClosure: viewModelState.builderClosureOld,
            reuseIdentifier: viewModelState.reuseIdentifier
        )
    }
}
