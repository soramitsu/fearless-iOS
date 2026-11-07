import SoraFoundation
import BigInt
import SSFModels

final class StakingBondMorePresenter {
    let interactor: StakingBondMoreInteractorInputProtocol
    let wireframe: StakingBondMoreWireframeProtocol
    weak var view: StakingBondMoreViewProtocol?
    let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    let viewModelFactory: StakingBondMoreViewModelFactoryProtocol?
    let dataValidatingFactory: StakingDataValidatingFactoryProtocol
    let logger: LoggerProtocol?
    let viewModelState: StakingBondMoreViewModelState
    private let chainAsset: ChainAsset
    private let wallet: MetaAccountModel
    private let networkFeeViewModelFactory: NetworkFeeViewModelFactoryProtocol

    private var isClosed = false
    private var validationAttempt = UUID()

    private var priceData: PriceData? {
        chainAsset.asset.getPrice(for: wallet.selectedCurrency)
    }

    init(
        interactor: StakingBondMoreInteractorInputProtocol,
        wireframe: StakingBondMoreWireframeProtocol,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        viewModelFactory: StakingBondMoreViewModelFactoryProtocol?,
        viewModelState: StakingBondMoreViewModelState,
        dataValidatingFactory: StakingDataValidatingFactoryProtocol,
        networkFeeViewModelFactory: NetworkFeeViewModelFactoryProtocol,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        logger: LoggerProtocol? = nil
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.balanceViewModelFactory = balanceViewModelFactory
        self.viewModelFactory = viewModelFactory
        self.viewModelState = viewModelState
        self.dataValidatingFactory = dataValidatingFactory
        self.networkFeeViewModelFactory = networkFeeViewModelFactory
        self.chainAsset = chainAsset
        self.wallet = wallet
        self.logger = logger
    }

    private func estimateFee() {
        guard viewModelState.fee == nil else {
            return
        }

        interactor.estimateFee(
            reuseIdentifier: viewModelState.feeReuseIdentifier,
            builderClosure: viewModelState.builderClosure
        )
    }
}

extension StakingBondMorePresenter: StakingBondMoreInteractorOutputProtocol {}

extension StakingBondMorePresenter: StakingBondMorePresenterProtocol {
    func didTapBackButton() {
        isClosed = true
        validationAttempt = UUID()
        wireframe.dismiss(view: view)
    }

    func setup() {
        viewModelState.setStateListener(self)

        provideAmountInputViewModel()
        provideHintsViewModel()
        provideFee()

        interactor.setup()

        estimateFee()
    }

    func handleContinueAction() {
        guard !isClosed, let view = view, let flow = viewModelState.bondMoreConfirmationFlow else { return }
        let attempt = UUID()
        validationAttempt = attempt
        let locale = view.localizationManager?.selectedLocale ?? Locale.current
        DataValidationRunner(validators: viewModelState.validators(using: locale)).runValidation { [weak self, weak view] in
            guard let self = self, let view = view,
                  !self.isClosed, self.view === view, self.validationAttempt == attempt else { return }
            self.wireframe.showConfirmation(
                from: view, flow: flow, chainAsset: self.chainAsset, wallet: self.wallet
            )
        }
    }

    func updateAmount(_ newValue: Decimal) {
        viewModelState.updateAmount(newValue)
    }

    func selectAmountPercentage(_ percentage: Float) {
        viewModelState.selectAmountPercentage(percentage)
    }
}

extension StakingBondMorePresenter: StakingBondMoreModelStateListener {
    func didReceiveError(error: Error) {
        logger?.error("Did receive account info error: \(error)")
    }

    func feeParametersDidChanged(viewModelState: StakingBondMoreViewModelState) {
        interactor.estimateFee(
            reuseIdentifier: viewModelState.feeReuseIdentifier,
            builderClosure: viewModelState.builderClosure
        )
    }

    func provideAmountInputViewModel() {
        let viewModel = balanceViewModelFactory.createBalanceInputViewModel(viewModelState.amount)
        view?.didReceiveInput(viewModel: viewModel)
    }

    func provideFee() {
        if let fee = viewModelState.fee {
            let balanceViewModel = balanceViewModelFactory.balanceFromPrice(fee, priceData: priceData, usageCase: .detailsCrypto)
            let viewModel = networkFeeViewModelFactory.createViewModel(
                from: balanceViewModel
            )
            view?.didReceiveFee(viewModel: viewModel)
        } else {
            view?.didReceiveFee(viewModel: nil)
        }
    }

    func provideAsset() {
        guard let view = view, !isClosed else { return }
        let viewModel = balanceViewModelFactory.createAssetBalanceViewModel(
            viewModelState.amount,
            balance: viewModelState.balance ?? .zero,
            priceData: priceData
        )
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self = self, let view = view,
                  !self.isClosed, self.view === view else { return }
            view.didReceiveAsset(viewModel: viewModel)
        }
    }

    func didReceiveInsufficientlyFundsError() {
        if let view = view {
            wireframe.presentAmountTooHigh(
                from: view,
                locale: view.localizationManager?.selectedLocale
            )
        }
    }

    func provideAccountViewModel() {
        let locale = view?.localizationManager?.selectedLocale ?? Locale.current

        if let viewModel = viewModelFactory?.buildAccountViewModel(viewModelState: viewModelState, locale: locale) {
            view?.didReceiveAccount(viewModel: viewModel)
        }
    }

    func provideCollatorViewModel() {
        let locale = view?.localizationManager?.selectedLocale ?? Locale.current

        if let viewModel = viewModelFactory?.buildCollatorViewModel(
            viewModelState: viewModelState,
            locale: locale
        ) {
            view?.didReceiveCollator(viewModel: viewModel)
        }
    }

    func provideHintsViewModel() {
        let locale = view?.localizationManager?.selectedLocale ?? Locale.current

        let viewModel = viewModelFactory?.buildHintViewModel(
            viewModelState: viewModelState,
            locale: locale
        )
        view?.didReceiveHints(viewModel: viewModel)
    }
}
