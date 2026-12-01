import Foundation
import BigInt
import SSFModels

final class StakingBondMoreConfirmationPresenter {
    weak var view: StakingBondMoreConfirmationViewProtocol?
    let wireframe: StakingBondMoreConfirmationWireframeProtocol
    let interactor: StakingBondMoreConfirmationInteractorInputProtocol

    let confirmViewModelFactory: StakingBondMoreConfirmViewModelFactoryProtocol
    let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    let viewModelState: StakingBondMoreConfirmationViewModelState
    let dataValidatingFactory: StakingDataValidatingFactoryProtocol
    let chainAsset: ChainAsset
    let logger: LoggerProtocol?
    let wallet: MetaAccountModel
    private let submissionAuthorizer: SubmissionAuthorizing

    private enum SubmissionState { case idle, submitting, closed }
    private var submissionState: SubmissionState = .idle
    private weak var submittingView: StakingBondMoreConfirmationViewProtocol?
    private var validationAttempt = UUID()

    private var priceData: PriceData? {
        chainAsset.asset.getPrice(for: wallet.selectedCurrency)
    }

    init(
        interactor: StakingBondMoreConfirmationInteractorInputProtocol,
        wireframe: StakingBondMoreConfirmationWireframeProtocol,
        confirmViewModelFactory: StakingBondMoreConfirmViewModelFactoryProtocol,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        viewModelState: StakingBondMoreConfirmationViewModelState,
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

extension StakingBondMoreConfirmationPresenter: StakingBondMoreConfirmationPresenterProtocol {
    func didTapBackButton() {
        validationAttempt = UUID()
        submissionState = .closed
        submittingView = nil
        wireframe.dismiss(view: view)
    }

    func setup() {
        viewModelState.setStateListener(self)

        provideConfirmationViewModel()
        provideAssetViewModel()
        provideFeeViewModel()

        interactor.setup()

        refreshFeeIfNeeded()
    }

    func confirm() {
        let locale = view?.localizationManager?.selectedLocale ?? Locale.current
        DataValidationRunner(validators: viewModelState.validators(using: locale)).runValidation { [weak self] in
            guard let self = self else { return }
            self.submissionAuthorizer.performAuthorized(from: self.view) { [weak self] in
                guard let strongSelf = self, let builderClosure = strongSelf.viewModelState.builderClosure else {
                    return
                }

                strongSelf.view?.didStartLoading()
                FWTransferEvents.report(.authorised, to: strongSelf.view)

                strongSelf.interactor.submit(builderClosure: builderClosure)
            }
        }
    }

    func selectAccount() {
        guard let view = view, let address = viewModelState.accountAddress else { return }

        let locale = view.localizationManager?.selectedLocale ?? Locale.current
        wireframe.presentAccountOptions(from: view, address: address, chain: chainAsset.chain, locale: locale)
    }
}

extension StakingBondMoreConfirmationPresenter: StakingBondMoreConfirmationOutputProtocol {
    func didSubmitBonding(result: Result<String, Error>) {
        guard submissionState == .submitting else { return }
        let originalView = submittingView
        submittingView = nil
        guard let view = view, originalView === view else {
            submissionState = .closed
            return
        }

        FWTransferEvents.report(FWTransferEvents.extrinsic(result), to: view)
        switch result {
        case let .success(hash):
            wireframe.complete(from: view, chainAsset: chainAsset, extrinsicHash: hash)
        case .failure:
            wireframe.presentExtrinsicFailed(from: view, locale: view.localizationManager?.selectedLocale)
        }
    }
}

extension StakingBondMoreConfirmationPresenter: StakingBondMoreConfirmationModelStateListener {
    func didReceiveError(error: Error) {
        logger?.error("StakingBondMoreConfirmationPresenter didReceiveError: \(error)")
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
        let assetViewModel = balanceViewModelFactory.createAssetBalanceViewModel(
            viewModelState.amount,
            balance: viewModelState.balance,
            priceData: priceData
        )

        view?.didReceiveAsset(viewModel: assetViewModel)
    }

    func provideConfirmationViewModel() {
        guard let view = view, submissionState != .closed else { return }
        let locale = view.selectedLocale

        do {
            guard let viewModel = try confirmViewModelFactory.createViewModel(
                account: wallet,
                amount: viewModelState.amount,
                state: viewModelState,
                locale: locale,
                priceData: priceData
            ) else {
                return
            }

            DispatchQueue.main.async { [weak self, weak view] in
                guard let self = self, let view = view,
                      self.view === view, self.submissionState != .closed else { return }
                view.didReceiveConfirmation(viewModel: viewModel)
            }
        } catch {
            logger?.error("Did receive view model factory error: \(error)")
        }
    }

    func refreshFeeIfNeeded() {
        guard viewModelState.fee == nil else {
            return
        }

        interactor.estimateFee(
            builderClosure: viewModelState.builderClosure,
            reuseIdentifier: viewModelState.feeReuseIdentifier
        )
    }
}
