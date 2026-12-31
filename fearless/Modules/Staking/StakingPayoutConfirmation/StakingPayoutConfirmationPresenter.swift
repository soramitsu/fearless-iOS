import Foundation
import BigInt
import SSFModels

final class StakingPayoutConfirmationPresenter {
    weak var view: StakingPayoutConfirmationViewProtocol?
    var wireframe: StakingPayoutConfirmationWireframeProtocol!
    var interactor: StakingPayoutConfirmationInteractorInputProtocol!

    private let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    private let payoutConfirmViewModelFactory: StakingPayoutConfirmationViewModelFactoryProtocol
    private let dataValidatingFactory: StakingDataValidatingFactoryProtocol
    private let chainAsset: ChainAsset
    private let logger: LoggerProtocol?
    private let viewModelState: StakingPayoutConfirmationViewModelState
    private let wallet: MetaAccountModel
    private let submissionAuthorizer: SubmissionAuthorizing

    private enum SubmissionState {
        case idle
        case authorizing
        case submitting
        case closed
    }

    private var submissionState: SubmissionState = .idle
    private weak var submittingView: StakingPayoutConfirmationViewProtocol?
    private var loadingStarted = false
    private var validationAttempt = UUID()

    init(
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        payoutConfirmViewModelFactory: StakingPayoutConfirmationViewModelFactoryProtocol,
        dataValidatingFactory: StakingDataValidatingFactoryProtocol,
        chainAsset: ChainAsset,
        logger: LoggerProtocol? = nil,
        viewModelState: StakingPayoutConfirmationViewModelState,
        wallet: MetaAccountModel,
        submissionAuthorizer: SubmissionAuthorizing = SubmissionAuthorizer()
    ) {
        self.submissionAuthorizer = submissionAuthorizer
        self.balanceViewModelFactory = balanceViewModelFactory
        self.payoutConfirmViewModelFactory = payoutConfirmViewModelFactory
        self.dataValidatingFactory = dataValidatingFactory
        self.chainAsset = chainAsset
        self.logger = logger
        self.viewModelState = viewModelState
        self.wallet = wallet
    }

    // MARK: - Private functions

    private func finishSubmission(ended: Bool) -> StakingPayoutConfirmationViewProtocol? {
        guard submissionState == .submitting else { return nil }
        let originalView = submittingView
        submittingView = nil
        loadingStarted = false
        guard let view = view, originalView === view else {
            submissionState = .closed
            return nil
        }
        let completedAttempt = validationAttempt
        let completedState: SubmissionState = ended ? .closed : .idle
        submissionState = completedState
        view.didStopLoading()
        guard self.view === view,
              validationAttempt == completedAttempt,
              submissionState == completedState else { return nil }
        return view
    }

    private func handle(error: Error, from view: StakingPayoutConfirmationViewProtocol) {
        let locale = view.localizationManager?.selectedLocale

        if wireframe.presentPendingSend(error, from: view, locale: locale) {
            return
        }
        if !wireframe.present(error: error, from: view, locale: locale) {
            _ = wireframe.present(error: CommonError.undefined, from: view, locale: locale)
            logger?.error("Did receive error: \(error)")
        }
    }
}

extension StakingPayoutConfirmationPresenter: StakingPayoutConfirmationInteractorOutputProtocol {}

extension StakingPayoutConfirmationPresenter: StakingPayoutConfirmationPresenterProtocol {
    func setup() {
        viewModelState.setStateListener(self)

        provideFee()
        interactor.setup()

        interactor.estimateFee(builderClosure: viewModelState.builderClosure)
    }

    func proceed() {
        guard let view = view, submissionState == .idle else { return }
        let attempt = UUID()
        validationAttempt = attempt
        let locale = view.localizationManager?.selectedLocale ?? Locale.current
        if viewModelState.fee == nil {
            interactor.estimateFee(builderClosure: viewModelState.builderClosure)
        }

        DataValidationRunner(validators: viewModelState.validators(using: locale)).runValidation { [weak self, weak view] in
            guard let strongSelf = self,
                  let view = view,
                  strongSelf.view === view,
                  strongSelf.validationAttempt == attempt,
                  strongSelf.submissionState == .idle else {
                return
            }

            guard let fee = strongSelf.viewModelState.fee else { return }
            // Relaychain payouts build their batch inside the strategy. Pool claims provide the call here.
            let builder = strongSelf.viewModelState.builderClosure
            strongSelf.submissionState = .authorizing
            strongSelf.submissionAuthorizer.authorizeSubmission(from: view) { [weak self, weak view] granted in
                guard let self, self.validationAttempt == attempt, self.submissionState == .authorizing else { return }
                self.submissionState = .idle
                guard granted, let view, self.view === view, self.viewModelState.fee == fee else { return }
                self.submissionState = .submitting
                self.submittingView = view
                self.loadingStarted = false
                self.interactor.submitPayout(builderClosure: builder)
            }
        }
    }

    func presentAccountOptions(for viewModel: AccountInfoViewModel) {
        let locale = view?.localizationManager?.selectedLocale ?? Locale.current

        if let view = view {
            wireframe.presentAccountOptions(
                from: view,
                address: viewModel.address,
                chain: chainAsset.chain,
                locale: locale
            )
        }
    }

    func didTapBackButton() {
        validationAttempt = UUID()
        submissionState = .closed
        submittingView = nil
        loadingStarted = false
        wireframe.dismiss(view: view)
    }
}

extension StakingPayoutConfirmationPresenter: StakingPayoutConfirmationModelStateListener {
    func didReceiveError(error: Error) {
        logger?.error("StakingPayoutConfirmationPresenter:didReceiveError: \(error)")
    }

    func didStartPayout() {
        guard submissionState == .submitting, !loadingStarted,
              let view = view, submittingView === view else { return }
        loadingStarted = true
        view.didStartLoading()
        FWTransferEvents.report(.authorised, to: view)
    }

    func didCompletePayout(txHashes: [String]) {
        guard let view = finishSubmission(ended: true) else { return }
        FWTransferEvents.report(FWTransferEvents.payouts(txHashes), to: view)
        for txHash in txHashes {
            logger?.info("Did send payouts: \(txHash)")
            PendingSendReceipts.seenBriefly(hash: txHash, over: view)
        }

        wireframe.complete(from: view)
    }

    func didCompletePayout(result: SubmitExtrinsicResult) {
        switch result {
        case let .success(txHash):
            guard let view = finishSubmission(ended: true) else { return }
            FWTransferEvents.report(FWTransferEvents.extrinsic(result), to: view)
            logger?.info("Did send payouts \(txHash)")
            PendingSendReceipts.seenBriefly(hash: txHash, over: view)
            wireframe.complete(from: view)
        case let .failure(error):
            didFailPayout(error: error)
        }
    }

    func didFailPayout(error: Error) {
        let event = FWTransferEvents.failure(error)
        // An unknown outcome ends the screen; a held or refused payout may be tried again.
        guard let view = finishSubmission(ended: event == .outcomeUnknown) else { return }
        FWTransferEvents.report(event, to: view)
        handle(error: error, from: view)
    }

    func provideFee() {
        if let fee = viewModelState.fee {
            let price = chainAsset.chain.utilityChainAssets().first?.asset.getPrice(for: wallet.selectedCurrency)
            let viewModel = balanceViewModelFactory.balanceFromPrice(fee, priceData: price, usageCase: .detailsCrypto)
            view?.didReceive(feeViewModel: viewModel)
        } else {
            view?.didReceive(feeViewModel: nil)
        }
    }

    func provideViewModel() {
        let price = chainAsset.asset.getPrice(for: wallet.selectedCurrency)
        let viewModel = payoutConfirmViewModelFactory.createPayoutConfirmViewModel(
            viewModelState: viewModelState,
            priceData: price
        )

        view?.didRecieve(viewModel: viewModel)

        let singleViewModel = payoutConfirmViewModelFactory.createSinglePayoutConfirmationViewModel(
            viewModelState: viewModelState,
            priceData: price
        )

        view?.didReceive(singleViewModel: singleViewModel)
    }
}
