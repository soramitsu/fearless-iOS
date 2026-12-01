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
    private let submissionAuthorizer: SubmissionAuthorizing

    private enum SubmissionState {
        case idle
        case submitting
        case closed
    }

    private var submissionState: SubmissionState = .idle
    private weak var submittingView: StakingUnbondConfirmViewProtocol?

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
        let locale = view?.localizationManager?.selectedLocale ?? Locale.current
        DataValidationRunner(validators: viewModelState.validators(using: locale)).runValidation { [weak self] in
            guard let self = self else { return }
            self.submissionAuthorizer.performAuthorized(from: self.view) { [weak self] in
                guard let strongSelf = self else {
                    return
                }

                strongSelf.view?.didStartLoading()
                FWTransferEvents.report(.authorised, to: strongSelf.view)

                strongSelf.interactor.submit(builderClosure: strongSelf.viewModelState.builderClosure)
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
        switch result {
        case .success:
            submissionState = .closed
        case .failure:
            submissionState = .idle
        }
        let originalView = submittingView
        submittingView = nil
        guard let view = view, originalView === view else {
            return
        }
        view.didStopLoading()

        FWTransferEvents.report(FWTransferEvents.extrinsic(result), to: view)
        switch result {
        case let .success(result):
            wireframe.complete(on: view, hash: result, chainAsset: chainAsset)
        case .failure:
            wireframe.presentExtrinsicFailed(from: view, locale: view.localizationManager?.selectedLocale)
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
