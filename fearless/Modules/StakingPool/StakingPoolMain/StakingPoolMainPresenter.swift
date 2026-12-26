import Foundation
import SoraFoundation
import BigInt
import SSFModels

final class StakingPoolMainPresenter {
    // MARK: Private properties

    weak var view: StakingPoolMainViewInput?
    let router: StakingPoolMainRouterInput
    let interactor: StakingPoolMainInteractorInput
    var balanceViewModelFactory: BalanceViewModelFactoryProtocol {
        didSet {
            viewModelFactory.replaceBalanceViewModelFactory(balanceViewModelFactory: balanceViewModelFactory)
        }
    }

    weak var moduleOutput: StakingMainModuleOutput?
    weak var stakingManagmentModuleInput: StakingPoolManagementModuleInput?
    let viewModelFactory: StakingPoolMainViewModelFactoryProtocol
    let logger: LoggerProtocol?

    var wallet: MetaAccountModel
    var chainAsset: ChainAsset
    var accountInfo: AccountInfo?
    var balance: Decimal?
    var rewardCalculatorEngine: RewardCalculatorEngineProtocol?
    var era: EraIndex?
    var eraStakersInfo: EraStakersInfo?
    var eraCountdown: EraCountdown?
    var stakeInfo: StakingPoolMember?
    var poolInfo: StakingPool?
    var poolRewards: StakingPoolRewards?
    var palletId: Data?
    var poolAccountInfo: AccountInfo?
    var existentialDeposit: BigUInt?
    var nomination: Nomination?
    var pendingRewards: BigUInt?

    var inputResult: AmountInputResult?
    var contextId = UUID()

    // MARK: - Constructors

    init(
        interactor: StakingPoolMainInteractorInput,
        router: StakingPoolMainRouterInput,
        localizationManager: LocalizationManagerProtocol,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        moduleOutput: StakingMainModuleOutput?,
        viewModelFactory: StakingPoolMainViewModelFactoryProtocol,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        logger: LoggerProtocol?
    ) {
        self.interactor = interactor
        self.router = router
        self.balanceViewModelFactory = balanceViewModelFactory
        self.moduleOutput = moduleOutput
        self.viewModelFactory = viewModelFactory
        self.chainAsset = chainAsset
        self.wallet = wallet
        self.logger = logger
        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    func provideBalanceViewModel() {
        if let availableValue = accountInfo?.data.stakingAvailable {
            balance = Decimal.fromSubstrateAmount(
                availableValue,
                precision: Int16(chainAsset.asset.precision)
            )
        } else {
            balance = 0.0
        }

        let balanceViewModel = balanceViewModelFactory.balanceFromPrice(
            balance ?? 0.0,
            priceData: nil,
            usageCase: .listCrypto
        ).value(for: selectedLocale)

        let contextId = contextId
        DispatchQueue.main.async { [weak self] in
            guard let self, self.contextId == contextId else { return }
            self.view?.didReceiveBalanceViewModel(balanceViewModel)
        }
    }

    func provideRewardEstimationViewModel() {
        let viewModel = viewModelFactory.createEstimationViewModel(
            for: chainAsset,
            accountInfo: accountInfo,
            amount: inputResult?.absoluteValue(from: balance ?? 0.0),
            priceData: chainAsset.asset.getPrice(for: wallet.selectedCurrency),
            calculatorEngine: rewardCalculatorEngine
        )

        let contextId = contextId
        DispatchQueue.main.async { [weak self] in
            guard let self, self.contextId == contextId else { return }
            self.view?.didReceiveEstimationViewModel(viewModel)
        }
    }

    @discardableResult
    func provideStakeInfoViewModel() -> LocalizableResource<NominationViewModelProtocol>? {
        let contextId = contextId
        guard let stakeInfo = stakeInfo,
              let pendingRewards = pendingRewards,
              let poolInfo = poolInfo
        else {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.contextId == contextId else { return }
                self.view?.didReceiveNominatorStateViewModel(nil)
            }

            return nil
        }

        let viewModel = viewModelFactory.buildNominatorStateViewModel(
            stakeInfo: stakeInfo,
            chainAsset: chainAsset,
            era: era,
            poolInfo: poolInfo,
            nomination: nomination,
            pendingRewards: pendingRewards
        )

        DispatchQueue.main.async { [weak self] in
            guard let self, self.contextId == contextId else { return }
            self.view?.didReceiveNominatorStateViewModel(viewModel)
        }

        guard let status = viewModel?.value(for: selectedLocale).status else {
            return nil
        }
        stakingManagmentModuleInput?.didChange(status: status)

        return viewModel
    }

    func fetchPoolNomination() {
        guard
            let poolStashAccountId = fetchPoolAccount(for: .stash) else {
            return
        }

        interactor.fetchPoolNomination(poolStashAccountId: poolStashAccountId)
    }

    func fetchPoolBalance() {
        guard
            let poolRewardAccountId = fetchPoolAccount(for: .rewards) else {
            return
        }

        interactor.fetchPoolBalance(poolRewardAccountId: poolRewardAccountId)
    }

    func fetchPoolAccount(for type: PoolAccount) -> AccountId? {
        guard
            let palletIdData = palletId,
            let poolId = poolInfo?.id,
            let poolIdUintValue = UInt(poolId)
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
        let poolAccountId = Data("modl".utf8) + palletIdData + indexData + poolIdData + emptyH256

        return poolAccountId[0 ... 31]
    }

    func resetContext() {
        contextId = UUID()
        accountInfo = nil
        balance = nil
        rewardCalculatorEngine = nil
        era = nil
        eraStakersInfo = nil
        eraCountdown = nil
        stakeInfo = nil
        poolInfo = nil
        poolRewards = nil
        palletId = nil
        poolAccountInfo = nil
        existentialDeposit = nil
        nomination = nil
        pendingRewards = nil
        provideStakeInfoViewModel()
    }

    func performChangeValidatorsAction() {
        router.showPoolValidators(
            from: view,
            chainAsset: chainAsset,
            wallet: wallet
        )
    }
}

// MARK: - StakingPoolMainViewOutput

extension StakingPoolMainPresenter: StakingPoolMainViewOutput {
    func didLoad(view: StakingPoolMainViewInput) {
        self.view = view
        view.didReceiveNominatorStateViewModel(nil)
        interactor.setup(with: self)
    }

    func didTapSelectAsset() {
        router.showChainAssetSelection(
            from: view,
            type: .pool(chainAsset: chainAsset),
            delegate: self
        )
    }

    func didTapStartStaking() {
        router.showSetupAmount(
            from: view,
            amount: inputResult?.absoluteValue(from: balance ?? 0.0),
            chainAsset: chainAsset,
            wallet: wallet
        )
    }

    func didTapAccountSelection() {
        router.showAccountsSelection(from: view, moduleOutput: self)
    }

    func performRewardInfoAction() {
        guard let rewardCalculator = rewardCalculatorEngine else {
            return
        }

        let maxReward = rewardCalculator.calculatorReturn(isCompound: true, period: .year, type: .max())
        let avgReward = rewardCalculator.calculatorReturn(isCompound: true, period: .year, type: .avg)
        let maxRewardTitle = rewardCalculator.maxEarningsTitle(locale: selectedLocale)
        let avgRewardTitle = rewardCalculator.avgEarningTitle(locale: selectedLocale)

        router.showRewardDetails(
            from: view,
            maxReward: (maxRewardTitle, maxReward),
            avgReward: (avgRewardTitle, avgReward)
        )
    }

    func updateAmount(_ newValue: Decimal) {
        inputResult = .absolute(newValue)

        provideRewardEstimationViewModel()
    }

    func selectAmountPercentage(_ percentage: Float) {
        inputResult = .rate(Decimal(Double(percentage)))

        provideRewardEstimationViewModel()
    }

    func networkInfoViewDidChangeExpansion(isExpanded: Bool) {
        interactor.saveNetworkInfoViewExpansion(isExpanded: isExpanded)
    }

    func didTapStakeInfoView() {
        let status = provideStakeInfoViewModel()?.value(for: selectedLocale).status
        let input = router.showStakingManagement(
            chainAsset: chainAsset,
            wallet: wallet,
            status: status,
            from: view
        )
        stakingManagmentModuleInput = input
    }

    func didTapStatusView() {
        switch poolInfo?.info.state {
        case .open:
            if (nomination?.targets).isNullOrEmpty != false {
                performChangeValidatorsAction()
            } else {
                didTapStakeInfoView()
            }
        case .blocked, .destroying:
            break
        case .none:
            break
        }
    }
}

// MARK: - Localizable

extension StakingPoolMainPresenter: Localizable {
    func applyLocalization() {}
}

extension StakingPoolMainPresenter: StakingPoolMainModuleInput {}

extension StakingPoolMainPresenter: AssetSelectionDelegate {
    func assetSelection(
        view _: ChainSelectionViewProtocol,
        didCompleteWith chainAsset: ChainAsset,
        context: Any?
    ) {
        guard let type = context as? AssetSelectionStakingType, let chainAsset = type.chainAsset else {
            return
        }

        interactor.save(chainAsset: chainAsset)

        switch type {
        case .normal:
            moduleOutput?.didSwitchStakingType(type)
        case .pool:
            break
        }
    }
}

extension StakingPoolMainPresenter: WalletsManagmentModuleOutput {
    func showAddNewWallet() {
        router.showCreateNewWallet(from: view)
    }

    func showImportWallet(defaultSource: AccountImportSource) {
        router.showImportWallet(defaultSource: defaultSource, from: view)
    }

    func showImportGoogle() {
        router.showBackupSelectWallet(from: view)
    }

    func showGetPreinstalledWallet() {
        router.showGetPreinstalledWallet(from: view)
    }
}
