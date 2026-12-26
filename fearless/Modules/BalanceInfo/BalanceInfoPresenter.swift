import Foundation
import SoraFoundation
import BigInt

final class BalanceInfoPresenter {
    // MARK: Private properties

    private weak var view: BalanceInfoViewInput?
    private let router: BalanceInfoRouterInput
    private let interactor: BalanceInfoInteractorInput
    private let eventCenter: EventCenterProtocol

    private let balanceInfoViewModelFactoryProtocol: BalanceInfoViewModelFactoryProtocol
    private let logger: LoggerProtocol

    private var balances: WalletBalanceInfos = [:]
    private var hasBalances = false
    private var contextId = UUID()
    private var minimumBalance: BigUInt?
    private var balanceLocks: BalanceLocks?

    // MARK: - Constructors

    init(
        balanceInfoViewModelFactoryProtocol: BalanceInfoViewModelFactoryProtocol,
        interactor: BalanceInfoInteractorInput,
        router: BalanceInfoRouterInput,
        logger: LoggerProtocol,
        localizationManager: LocalizationManagerProtocol,
        eventCenter: EventCenterProtocol
    ) {
        self.balanceInfoViewModelFactoryProtocol = balanceInfoViewModelFactoryProtocol
        self.interactor = interactor
        self.router = router
        self.logger = logger
        self.eventCenter = eventCenter
        self.localizationManager = localizationManager

        eventCenter.add(observer: self, dispatchIn: .main)
    }

    // MARK: - Private methods

    private func buildBalance() {
        guard hasBalances else { return }
        let contextId = contextId
        let viewModel = balanceInfoViewModelFactoryProtocol.buildBalanceInfo(
            with: interactor.balanceInfoType,
            balances: balances,
            infoButtonEnabled: balanceLocks != nil,
            locale: selectedLocale
        )

        DispatchQueue.main.async { [weak self] in
            guard let self, self.contextId == contextId else { return }
            self.view?.didReceiveViewModel(viewModel)
        }
    }
}

// MARK: - BalanceInfoViewOutput

extension BalanceInfoPresenter: BalanceInfoViewOutput {
    func didLoad(view: BalanceInfoViewInput) {
        self.view = view
        interactor.setup(with: self)
        view.didReceiveViewModel(nil)
    }
}

// MARK: - BalanceInfoInteractorOutput

extension BalanceInfoPresenter: BalanceInfoInteractorOutput {
    func didReceiveWalletBalancesResult(_ result: WalletBalancesResult) {
        switch result {
        case let .success(balances):
            self.balances = balances
            hasBalances = true
            buildBalance()
        case let .failure(error):
            logger.error(error.localizedDescription)
        }
    }

    func didReceiveMinimumBalance(result: Result<BigUInt, Error>) {
        switch result {
        case let .success(minimumBalance):
            self.minimumBalance = minimumBalance
        case let .failure(error):
            logger.error("Did receive minimum balance error: \(error)")
        }
    }

    func didReceiveBalanceLocks(result: Result<BalanceLocks?, Error>) {
        switch result {
        case let .success(balanceLocks):
            self.balanceLocks = balanceLocks
            buildBalance()
        case let .failure(error):
            logger.error("Did receive balance locks error: \(error)")
        }
    }
}

// MARK: - Localizable

extension BalanceInfoPresenter: Localizable {
    func applyLocalization() {
        buildBalance()
    }
}

extension BalanceInfoPresenter: BalanceInfoModuleInput {
    func replace(infoType: BalanceInfoType) {
        contextId = UUID()
        balances = [:]
        hasBalances = false
        minimumBalance = nil
        balanceLocks = nil
        view?.didReceiveViewModel(nil)
        interactor.balanceInfoType = infoType
        interactor.fetchBalanceInfo()
    }
}

extension BalanceInfoPresenter: EventVisitorProtocol {
    func processSelectedAccountChanged(event: SelectedAccountChanged) {
        switch interactor.balanceInfoType {
        case let .chainAsset(_, chainAsset):
            let newType = BalanceInfoType.chainAsset(wallet: event.account, chainAsset: chainAsset)
            replace(infoType: newType)

        case .wallet:
            let newType = BalanceInfoType.wallet(wallet: event.account)
            replace(infoType: newType)
        case let .chainAssets(chainAssets, _):
            let newType = BalanceInfoType.chainAssets(chainAssets: chainAssets, wallet: event.account)
            replace(infoType: newType)
        case .networkManagement:
            let newType = BalanceInfoType.networkManagement(wallet: event.account)
            replace(infoType: newType)
        }
    }
}
