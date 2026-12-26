import Foundation
import BigInt
import SSFModels

final class SelectValidatorsConfirmPresenter {
    weak var view: SelectValidatorsConfirmViewProtocol? {
        didSet {
            if oldValue !== view {
                validationId = nil
                if nominationPhase == .authorizing { nominationPhase = .idle }
            }
        }
    }

    private enum NominationPhase {
        case idle, authorizing, awaitingStart, loading, finishing, completed
    }

    private var nominationPhase: NominationPhase = .idle
    private weak var nominationView: SelectValidatorsConfirmViewProtocol?
    private var validationId: UUID?
    let wireframe: SelectValidatorsConfirmWireframeProtocol
    let interactor: SelectValidatorsConfirmInteractorInputProtocol

    private(set) var balance: Decimal?

    let logger: LoggerProtocol?
    let viewModelFactory: SelectValidatorsConfirmViewModelFactoryProtocol
    let viewModelState: SelectValidatorsConfirmViewModelState
    let dataValidatingFactory: StakingDataValidatingFactoryProtocol
    let chainAsset: ChainAsset
    private let submissionAuthorizer: SubmissionAuthorizing
    let wallet: MetaAccountModel

    private var priceData: PriceData? {
        chainAsset.asset.getPrice(for: wallet.selectedCurrency)
    }

    init(
        interactor: SelectValidatorsConfirmInteractorInputProtocol,
        wireframe: SelectValidatorsConfirmWireframeProtocol,
        viewModelFactory: SelectValidatorsConfirmViewModelFactoryProtocol,
        viewModelState: SelectValidatorsConfirmViewModelState,
        dataValidatingFactory: StakingDataValidatingFactoryProtocol,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        logger: LoggerProtocol? = nil,
        submissionAuthorizer: SubmissionAuthorizing = SubmissionAuthorizer()
    ) {
        self.submissionAuthorizer = submissionAuthorizer
        self.interactor = interactor
        self.wireframe = wireframe
        self.viewModelFactory = viewModelFactory
        self.viewModelState = viewModelState
        self.dataValidatingFactory = dataValidatingFactory
        self.logger = logger
        self.chainAsset = chainAsset
        self.wallet = wallet
    }

    private func handle(error: Error) {
        guard let view = view else {
            logger?.error("Did receive error: \(error)")
            return
        }
        let locale = view.localizationManager?.selectedLocale

        if let confirmError = error as? SelectValidatorsConfirmError {
            switch confirmError {
            case .notEnoughFunds:
                wireframe.presentAmountTooHigh(from: view, locale: locale)
            case .feeNotReceived:
                wireframe.presentFeeNotReceived(from: view, locale: locale)
            case let .missingController(address):
                wireframe.presentMissingController(from: view, address: address, locale: locale)
            case .extrinsicFailed:
                wireframe.presentExtrinsicFailed(from: view, locale: locale)
            }
        } else if !wireframe.presentPendingSend(error, from: view, locale: locale),
                  !wireframe.present(error: error, from: view, locale: locale) {
            logger?.error("Did receive error: \(error)")
        }
    }
}

extension SelectValidatorsConfirmPresenter: SelectValidatorsConfirmPresenterProtocol {
    func setup() {
        viewModelState.setStateListener(self)
        provideFee(viewModelState: viewModelState)

        interactor.setup()
        interactor.estimateFee(closure: viewModelState.createExtrinsicBuilderClosure())
    }

    func selectWalletAccount() {
        guard let walletAddress = viewModelState.walletAccountAddress else {
            return
        }

        if let view = view {
            let locale = view.localizationManager?.selectedLocale ?? Locale.current

            wireframe.presentAccountOptions(
                from: view,
                address: walletAddress,
                chain: chainAsset.chain,
                locale: locale
            )
        }
    }

    func selectPayoutAccount() {
        guard let address = viewModelState.payoutAccountAddress else {
            return
        }

        if let view = view {
            let locale = view.localizationManager?.selectedLocale ?? Locale.current

            wireframe.presentAccountOptions(
                from: view,
                address: address,
                chain: chainAsset.chain,
                locale: locale
            )
        }
    }

    func proceed() {
        guard nominationPhase == .idle, let view = view else {
            return
        }
        let validation = UUID()
        validationId = validation
        let locale = view.localizationManager?.selectedLocale ?? Locale.current

        let customValidators: [DataValidating] = viewModelState.validators(using: locale)
        let commonValidators: [DataValidating] = [
            dataValidatingFactory.has(fee: viewModelState.fee, locale: locale) { [weak self] in
                self?.feeParametersUpdated()
            }
        ]

        DataValidationRunner(validators: customValidators + commonValidators).runValidation { [weak self, weak view] in
            guard let self = self, let view = view,
                  self.validationId == validation, self.nominationPhase == .idle,
                  self.view === view else {
                return
            }
            guard let builder = self.viewModelState.createExtrinsicBuilderClosure() else {
                self.handle(error: SelectValidatorsConfirmError.extrinsicFailed)
                return
            }
            let reviewedFee = self.viewModelState.fee
            let reviewedAmount = self.viewModelState.amount
            let reviewedBalance = self.viewModelState.balance
            let availableBalance = self.balance
            self.nominationPhase = .authorizing
            self.submissionAuthorizer.authorizeSubmission(from: view) { [weak self, weak view] granted in
                guard let self, self.validationId == validation, self.nominationPhase == .authorizing else { return }
                self.validationId = nil
                self.nominationPhase = .idle
                guard granted, let view, self.view === view,
                      self.viewModelState.fee == reviewedFee, self.viewModelState.amount == reviewedAmount,
                      self.viewModelState.balance == reviewedBalance, self.balance == availableBalance else { return }
                self.nominationView = view
                self.nominationPhase = .awaitingStart
                self.interactor.submitNomination(closure: builder)
            }
        }
    }
}

extension SelectValidatorsConfirmPresenter: SelectValidatorsConfirmInteractorOutputProtocol {
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>) {
        switch result {
        case let .success(accountInfo):
            if let availableValue = accountInfo?.data.stakingAvailable {
                balance = Decimal.fromSubstrateAmount(
                    availableValue,
                    precision: Int16(chainAsset.asset.precision)
                )
            } else {
                balance = 0.0
            }

            provideAsset(viewModelState: viewModelState)
        case let .failure(error):
            didReceiveError(error: error)
        }
    }
}

extension SelectValidatorsConfirmPresenter: SelectValidatorsConfirmModelStateListener {
    func feeParametersUpdated() {
        interactor.estimateFee(closure: viewModelState.createExtrinsicBuilderClosure())
    }

    func didReceiveError(error: Error) {
        handle(error: error)
    }

    func provideConfirmationState(viewModelState: SelectValidatorsConfirmViewModelState) {
        guard let viewModel = try? viewModelFactory.buildViewModel(
            viewModelState: viewModelState
        ) else {
            return
        }

        view?.didReceive(confirmationViewModel: viewModel)

        provideAsset(viewModelState: viewModelState)
    }

    func provideHints(viewModelState: SelectValidatorsConfirmViewModelState) {
        guard let viewModel = viewModelFactory.buildHintsViewModel(viewModelState: viewModelState) else {
            return
        }

        view?.didReceive(hintsViewModel: viewModel)
    }

    func provideFee(viewModelState: SelectValidatorsConfirmViewModelState) {
        guard let viewModel = viewModelFactory.buildFeeViewModel(viewModelState: viewModelState, priceData: priceData) else {
            view?.didReceive(feeViewModel: nil)
            return
        }

        view?.didReceive(feeViewModel: viewModel)
    }

    func provideAsset(viewModelState: SelectValidatorsConfirmViewModelState) {
        guard
            let viewModel = viewModelFactory.buildAssetBalanceViewModel(
                viewModelState: viewModelState,
                priceData: priceData,
                balance: balance
            ) else {
            return
        }

        view?.didReceive(assetViewModel: viewModel)
    }

    func didStartNomination() {
        guard nominationPhase == .awaitingStart,
              let owner = nominationView, view === owner else {
            return
        }
        nominationPhase = .loading
        owner.didStartLoading()
        if view === owner, nominationPhase == .loading {
            FWTransferEvents.report(.authorised, to: owner)
        }
    }

    func didCompleteNomination(txHash: String) {
        finishNomination(ended: true) { owner in
            logger?.info("Did send nomination: \(txHash)")
            FWTransferEvents.report(.accepted, to: owner)
            wireframe.complete(chainAsset: chainAsset, txHash: txHash, from: owner)
        }
    }

    func didFailNomination(error: Error) {
        let event = FWTransferEvents.failure(error)
        // An unknown outcome ends the screen; a held or refused nomination may be tried again.
        finishNomination(ended: event == .outcomeUnknown) { owner in
            FWTransferEvents.report(event, to: owner)
            handle(error: error)
        }
    }

    private func finishNomination(ended: Bool, _ completion: (SelectValidatorsConfirmViewProtocol) -> Void) {
        guard nominationPhase == .awaitingStart || nominationPhase == .loading else {
            return
        }
        let owner = nominationView
        nominationView = nil
        nominationPhase = .finishing
        defer { nominationPhase = ended ? .completed : .idle }
        guard let owner = owner, view === owner else {
            return
        }
        owner.didStopLoading()
        guard view === owner else {
            return
        }
        completion(owner)
    }
}
