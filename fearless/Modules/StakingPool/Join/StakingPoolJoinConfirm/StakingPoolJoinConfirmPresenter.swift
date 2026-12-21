import Foundation
import SoraFoundation
import BigInt
import SSFModels

final class StakingPoolJoinConfirmPresenter {
    // MARK: Private properties

    private weak var view: StakingPoolJoinConfirmViewInput?
    private let router: StakingPoolJoinConfirmRouterInput
    private let interactor: StakingPoolJoinConfirmInteractorInput
    private let viewModelFactory: StakingPoolJoinConfirmViewModelFactoryProtocol
    private let inputAmount: Decimal
    private let pool: StakingPool
    private let wallet: MetaAccountModel
    private let chainAsset: ChainAsset
    private let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    private let logger: LoggerProtocol?
    private let submissionAuthorizer: SubmissionAuthorizing

    private enum SubmissionState: Equatable {
        case ready
        case authorizing(UUID)
        case submitting
        case handlingFailure
        case completed
        case dismissed
    }

    private var submissionState: SubmissionState = .ready
    private var fee: Decimal?
    private var palletId: Data?
    private var nomination: Nomination?
    private var nominationReceived: Bool = false

    // MARK: - Constructors

    init(
        interactor: StakingPoolJoinConfirmInteractorInput,
        router: StakingPoolJoinConfirmRouterInput,
        localizationManager: LocalizationManagerProtocol,
        viewModelFactory: StakingPoolJoinConfirmViewModelFactoryProtocol,
        inputAmount: Decimal,
        pool: StakingPool,
        wallet: MetaAccountModel,
        chainAsset: ChainAsset,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        logger: LoggerProtocol?,
        submissionAuthorizer: SubmissionAuthorizing = SubmissionAuthorizer()
    ) {
        self.submissionAuthorizer = submissionAuthorizer
        self.interactor = interactor
        self.router = router
        self.viewModelFactory = viewModelFactory
        self.inputAmount = inputAmount
        self.pool = pool
        self.wallet = wallet
        self.chainAsset = chainAsset
        self.balanceViewModelFactory = balanceViewModelFactory
        self.logger = logger
        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func provideViewModel() {
        let viewModel = viewModelFactory.buildViewModel(
            amount: inputAmount,
            pool: pool,
            wallet: wallet,
            locale: selectedLocale,
            poolNomination: nomination,
            nominationReceived: nominationReceived
        )

        view?.didReceive(confirmViewModel: viewModel)
    }

    private func provideFeeViewModel() {
        let priceData = chainAsset.asset.getPrice(for: wallet.selectedCurrency)
        let feeViewModel = fee
            .map { balanceViewModelFactory.balanceFromPrice($0, priceData: priceData, usageCase: .detailsCrypto) }?
            .value(for: selectedLocale)

        view?.didReceive(feeViewModel: feeViewModel)
    }

    private func fetchPoolAccount(for type: PoolAccount) -> AccountId? {
        guard
            let modPrefix = "modl".data(using: .utf8),
            let palletIdData = palletId,
            let poolIdUintValue = UInt(pool.id)
        else {
            return nil
        }

        var index: UInt8 = type.rawValue
        var poolIdValue = poolIdUintValue
        let indexData = Data(
            bytes: &index,
            count: MemoryLayout.size(ofValue: index)
        )

        let poolIdSize = MemoryLayout.size(ofValue: poolIdValue)
        let poolIdData = Data(
            bytes: &poolIdValue,
            count: poolIdSize
        )

        let emptyH256 = [UInt8](repeating: 0, count: 32)
        let poolAccountId = modPrefix + palletIdData + indexData + poolIdData + emptyH256

        return poolAccountId[0 ... 31]
    }

    private func providePoolNomination() {
        guard let stashAccountId = fetchPoolAccount(for: .stash) else {
            return
        }

        interactor.fetchPoolNomination(poolStashAccountId: stashAccountId)
    }
}

// MARK: - StakingPoolJoinConfirmViewOutput

extension StakingPoolJoinConfirmPresenter: StakingPoolJoinConfirmViewOutput {
    func didLoad(view: StakingPoolJoinConfirmViewInput) {
        self.view = view
        interactor.setup(with: self)

        provideViewModel()
        view.didReceive(feeViewModel: nil)
        interactor.estimateFee()
    }

    func didTapConfirmButton() {
        guard submissionState == .ready, let view else { return }
        let authorization = SubmissionState.authorizing(UUID())
        let reviewedFee = fee
        submissionState = authorization
        submissionAuthorizer.authorizeSubmission(from: view) { [weak self, weak view] granted in
            guard let self, self.submissionState == authorization else { return }
            self.submissionState = .ready
            guard granted, let view, self.view === view, self.fee == reviewedFee else { return }
            self.submissionState = .submitting
            view.didStartLoading()
            guard self.submissionState == .submitting, self.view === view else { return }
            self.interactor.submit()
        }
    }

    func didTapBackButton() {
        submissionState = .dismissed
        router.dismiss(view: view)
    }
}

// MARK: - StakingPoolJoinConfirmInteractorOutput

extension StakingPoolJoinConfirmPresenter: StakingPoolJoinConfirmInteractorOutput {
    func didReceive(error: Error) {
        logger?.error(error.localizedDescription)
    }

    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        switch result {
        case let .success(dispatchInfo):
            if let feeValue = BigUInt(string: dispatchInfo.fee) {
                fee = Decimal.fromSubstrateAmount(feeValue, precision: Int16(chainAsset.asset.precision))
            } else {
                fee = nil
            }

            provideFeeViewModel()
        case let .failure(error):
            fee = nil
            provideFeeViewModel()
            logger?.error("StakingPoolJoinConfirmPresenter.didReceiveFee.error: \(error)")
        }
    }

    func didReceive(extrinsicResult: SubmitExtrinsicResult) {
        guard submissionState == .submitting else {
            return
        }

        switch extrinsicResult {
        case let .success(hash):
            submissionState = .completed
            view?.didStopLoading()
            guard submissionState == .completed else {
                return
            }

            let title = R.string.localizable
                .commonTransactionSubmitted(preferredLanguages: selectedLocale.rLanguages)

            PendingSendReceipts.seenBriefly(hash: hash, over: view)
            router.complete(on: view, title: title)
        case let .failure(error):
            submissionState = .handlingFailure
            view?.didStopLoading()
            defer {
                if submissionState == .handlingFailure {
                    submissionState = .ready
                }
            }

            guard submissionState == .handlingFailure, let view = view else {
                return
            }

            if router.presentPendingSend(error, from: view, locale: selectedLocale) {
                // An unknown outcome ends the screen; a held or refused join may be tried again.
                if FWTransferEvents.failure(error) == .outcomeUnknown {
                    submissionState = .completed
                }
                return
            }

            if !router.present(error: error, from: view, locale: selectedLocale),
               submissionState == .handlingFailure {
                router.presentExtrinsicFailed(from: view, locale: selectedLocale)
            }
        }
    }

    func didReceive(palletIdResult: Result<Data, Error>) {
        switch palletIdResult {
        case let .success(palletId):
            self.palletId = palletId
            providePoolNomination()
        case let .failure(error):
            logger?.error(error.localizedDescription)
        }
    }

    func didReceive(nomination: Nomination?) {
        nominationReceived = true
        self.nomination = nomination
        provideViewModel()
    }
}

// MARK: - Localizable

extension StakingPoolJoinConfirmPresenter: Localizable {
    func applyLocalization() {
        provideViewModel()
        provideFeeViewModel()
    }
}

extension StakingPoolJoinConfirmPresenter: StakingPoolJoinConfirmModuleInput {}
