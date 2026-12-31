import Foundation
import SoraFoundation

import BigInt
import SSFModels

final class StakingPoolJoinConfigPresenter {
    // MARK: Private properties

    private weak var view: StakingPoolJoinConfigViewInput?
    private let router: StakingPoolJoinConfigRouterInput
    private let interactor: StakingPoolJoinConfigInteractorInput
    private let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    private let accountViewModelFactory: AccountViewModelFactoryProtocol
    private let wallet: MetaAccountModel
    private let chainAsset: ChainAsset
    private let logger: LoggerProtocol?
    private let dataValidatingFactory: StakingDataValidatingFactoryProtocol

    private var inputResult: AmountInputResult?
    private var balance: Decimal?
    private var amountViewModel: IAmountInputViewModel?
    private var fee: Decimal?
    private var minJoinBond: Decimal?
    private var existentialDeposit: BigUInt?
    private var totalAmount: BigUInt?

    private var priceData: PriceData? {
        chainAsset.asset.getPrice(for: wallet.selectedCurrency)
    }

    private var balanceMinusFeeAndED: Decimal {
        guard let balance, let fee, let existentialDeposit,
              let deposit = Decimal.fromSubstrateAmount(
                  existentialDeposit, precision: Int16(chainAsset.asset.precision)
              ) else { return .zero }
        return max(balance - fee - deposit, .zero)
    }

    // MARK: - Constructors

    init(
        interactor: StakingPoolJoinConfigInteractorInput,
        router: StakingPoolJoinConfigRouterInput,
        localizationManager: LocalizationManagerProtocol,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        accountViewModelFactory: AccountViewModelFactoryProtocol,
        wallet: MetaAccountModel,
        chainAsset: ChainAsset,
        logger: LoggerProtocol?,
        dataValidatingFactory: StakingDataValidatingFactoryProtocol,
        amount: Decimal?
    ) {
        self.interactor = interactor
        self.router = router
        self.balanceViewModelFactory = balanceViewModelFactory
        self.accountViewModelFactory = accountViewModelFactory
        self.wallet = wallet
        self.chainAsset = chainAsset
        self.logger = logger
        self.dataValidatingFactory = dataValidatingFactory

        if let amount = amount {
            inputResult = .absolute(amount)
        }

        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func provideAccountViewModel() {
        let title = R.string.localizable.poolStakingJoinTitle(
            preferredLanguages: selectedLocale.rLanguages
        )

        let accountViewModel = accountViewModelFactory.buildViewModel(
            title: title,
            address: wallet.name,
            locale: selectedLocale
        )

        view?.didReceiveAccountViewModel(accountViewModel)
    }

    private func provideAssetVewModel() {
        let inputAmount = inputResult?.absoluteValue(from: balanceMinusFeeAndED) ?? 0.0

        let assetBalanceViewModel = balanceViewModelFactory.createAssetBalanceViewModel(
            inputAmount,
            balance: balance,
            priceData: priceData
        ).value(for: selectedLocale)

        view?.didReceiveAssetBalanceViewModel(assetBalanceViewModel)
    }

    private func provideFeeViewModel() {
        guard let fee = fee else {
            view?.didReceiveFeeViewModel(nil)
            return
        }

        let feeViewModel = balanceViewModelFactory.balanceFromPrice(fee, priceData: priceData, usageCase: .detailsCrypto)
        view?.didReceiveFeeViewModel(feeViewModel.value(for: selectedLocale))
    }

    private func provideInputViewModel() {
        let inputAmount = inputResult?.absoluteValue(from: balanceMinusFeeAndED)

        let inputViewModel = balanceViewModelFactory.createBalanceInputViewModel(inputAmount)
            .value(for: selectedLocale)
        view?.didReceiveAmountInputViewModel(inputViewModel)
    }
}

// MARK: - StakingPoolJoinConfigViewOutput

extension StakingPoolJoinConfigPresenter: StakingPoolJoinConfigViewOutput {
    func selectAmountPercentage(_ percentage: Float) {
        guard fee != nil, existentialDeposit != nil else {
            return
        }

        inputResult = .rate(Decimal(Double(percentage)))
        provideInputViewModel()
        provideAssetVewModel()
        interactor.estimateFee()
    }

    func updateAmount(_ newValue: Decimal) {
        inputResult = .absolute(newValue)
        provideAssetVewModel()
        interactor.estimateFee()
    }

    func didTapBackButton() {
        router.dismiss(view: view)
    }

    func didTapContinueButton() {
        guard minJoinBond != nil else { return }
        let inputAmount = inputResult?.absoluteValue(from: balanceMinusFeeAndED) ?? 0.0
        let spendingAmount = (inputAmount + (fee ?? .zero)).toSubstrateAmount(precision: Int16(chainAsset.asset.precision))
        DataValidationRunner(validators: [
            dataValidatingFactory.canNominate(
                amount: inputAmount,
                minimalBalance: minJoinBond,
                minNominatorBond: minJoinBond,
                locale: selectedLocale
            ),
            dataValidatingFactory.has(fee: fee, locale: selectedLocale, onError: { [weak self] in
                self?.interactor.estimateFee()
            }),
            dataValidatingFactory.canPayFeeAndAmount(
                balance: balance,
                fee: fee,
                spendingAmount: inputAmount,
                locale: selectedLocale
            ),
            dataValidatingFactory.exsitentialDepositIsNotViolated(
                spendingAmount: spendingAmount,
                totalAmount: totalAmount,
                minimumBalance: existentialDeposit,
                locale: selectedLocale,
                chainAsset: chainAsset,
                canProceedIfViolated: false
            )
        ]).runValidation { [weak self] in
            guard let strongSelf = self else { return }
            strongSelf.router.presentPoolsList(
                from: strongSelf.view,
                chainAsset: strongSelf.chainAsset,
                wallet: strongSelf.wallet,
                inputAmount: inputAmount
            )
        }
    }

    func didLoad(view: StakingPoolJoinConfigViewInput) {
        self.view = view
        interactor.setup(with: self)

        view.didReceive(locale: selectedLocale)

        provideAccountViewModel()
        provideAssetVewModel()
        provideInputViewModel()

        interactor.estimateFee()
    }
}

// MARK: - StakingPoolJoinConfigInteractorOutput

extension StakingPoolJoinConfigPresenter: StakingPoolJoinConfigInteractorOutput {
    func didReceive(existentialDepositResult: Result<BigUInt, Error>) {
        switch existentialDepositResult {
        case let .success(existentialDeposit):
            self.existentialDeposit = existentialDeposit
        case let .failure(error):
            existentialDeposit = nil
            logger?.error(error.localizedDescription)
        }
        provideAssetVewModel()
        if case .rate = inputResult {
            provideInputViewModel()
        }
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>) {
        switch result {
        case let .success(accountInfo):
            totalAmount = accountInfo?.data.stakingAvailable

            if let accountInfo = accountInfo {
                balance = Decimal.fromSubstrateAmount(
                    accountInfo.data.stakingAvailable,
                    precision: Int16(chainAsset.asset.precision)
                )
            } else {
                balance = Decimal.zero
            }

        case let .failure(error):
            balance = nil
            totalAmount = nil
            logger?.error("StakingPoolJoinConfigPresenter.didReceiveAccountInfo.error: \(error)")
        }
        provideAssetVewModel()
        if case .rate = inputResult {
            provideInputViewModel()
        }
    }

    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        switch result {
        case let .success(dispatchInfo):
            if let feeValue = BigUInt(string: dispatchInfo.fee) {
                fee = Decimal.fromSubstrateAmount(feeValue, precision: Int16(chainAsset.asset.precision))
            } else {
                fee = nil
            }

        case let .failure(error):
            fee = nil
            logger?.error("StakingPoolJoinConfigPresenter.didReceiveFee.error: \(error)")
        }
        provideAssetVewModel()
        provideFeeViewModel()
        if case .rate = inputResult {
            provideInputViewModel()
        }
    }

    func didReceiveMinBond(_ minJoinBond: BigUInt?) {
        self.minJoinBond = minJoinBond.flatMap {
            Decimal.fromSubstrateAmount($0, precision: Int16(chainAsset.asset.precision))
        }
    }
}

// MARK: - Localizable

extension StakingPoolJoinConfigPresenter: Localizable {
    func applyLocalization() {
        provideFeeViewModel()
    }
}

extension StakingPoolJoinConfigPresenter: StakingPoolJoinConfigModuleInput {}
