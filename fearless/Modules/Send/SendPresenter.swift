import Foundation
import SoraFoundation
import BigInt
import SSFUtils
import SSFModels
import SSFQRService

final class SendPresenter {
    enum State {
        case initialSelection
        case normal
    }

    enum ValidationCase {
        case validateAmount(completionHandler: () -> Void)
        case validateAll
    }

    // MARK: Private properties

    weak var view: SendViewInput?
    let router: SendRouterInput
    let interactor: SendInteractorInput
    private let dataValidatingFactory: SendDataValidatingFactory
    let logger: LoggerProtocol?
    let wallet: MetaAccountModel
    let viewModelFactory: SendViewModelFactoryProtocol
    var initialData: SendFlowInitialData

    weak var moduleOutput: SendModuleOutput?

    var validationId = UUID()
    var recipientAddress: String? {
        didSet {
            if oldValue != recipientAddress {
                validationId = UUID()
            }
        }
    }

    var selectedChain: ChainModel?
    var selectedChainAsset: ChainAsset? {
        didSet {
            if oldValue?.identifier != selectedChainAsset?.identifier {
                resetAssetState()
            }
            DispatchQueue.main.async {
                self.checkSendAllVisibility()
                self.view?.setInputAccessoryView(visible: self.selectedChainAsset?.isBokolo == false)
            }
        }
    }

    var assetAccountInfo: NoneStateOptional<AssetAccountInfo?> = .none
    var frozenBalance: Decimal? {
        didSet {
            if oldValue != frozenBalance {
                validationId = UUID()
            }
        }
    }

    var selectedAsset: AssetModel?
    var balance: Decimal? {
        didSet {
            if oldValue != balance {
                validationId = UUID()
            }
        }
    }

    var utilityBalance: Decimal? {
        didSet {
            if oldValue != utilityBalance {
                validationId = UUID()
            }
        }
    }

    var tip: Decimal? {
        didSet {
            if oldValue != tip {
                validationId = UUID()
            }
        }
    }

    var tipValue: BigUInt?
    var fee: Decimal? {
        didSet {
            if oldValue != fee {
                validationId = UUID()
            }
        }
    }

    var minimumBalance: BigUInt? {
        didSet {
            if oldValue != minimumBalance {
                validationId = UUID()
            }
        }
    }

    var inputResult: AmountInputResult? {
        didSet { validationId = UUID() }
    }

    var scamInfo: ScamInfo?
    var state: State = .normal
    var eqUilibriumTotalBalance: Decimal? {
        didSet {
            if oldValue != eqUilibriumTotalBalance {
                validationId = UUID()
            }
        }
    }

    var sendAllEnabled: Bool = false
    private var balanceMinusFeeAndTip: Decimal {
        let feePaymentChainAsset = interactor.getFeePaymentChainAsset(for: selectedChainAsset)
        if feePaymentChainAsset?.identifier != selectedChainAsset?.identifier {
            return (balance ?? 0) - (frozenBalance ?? 0)
        }
        return (balance ?? 0) - (fee ?? 0) - (tip ?? 0) - (frozenBalance ?? 0)
    }

    private var freeBalance: Decimal {
        (balance ?? 0) - (frozenBalance ?? 0)
    }

    private var fullAmount: Decimal {
        let feePaymentChainAsset = interactor.getFeePaymentChainAsset(for: selectedChainAsset)
        if feePaymentChainAsset?.identifier != selectedChainAsset?.identifier {
            return balance ?? 0
        }
        return (balance ?? 0) + (fee ?? 0) + (tip ?? 0)
    }

    private var feeViewModel: BalanceViewModelProtocol?
    private var balanceViewModelFactoryByAsset: [String: BalanceViewModelFactoryProtocol] = [:]

    // MARK: - Bokolo cash properties

    private var bokoloCashId: Data?
    private var bokoloSwapValues: (swap: SwapValues, fee: Decimal?)?

    // MARK: - Constructors

    init(
        interactor: SendInteractorInput,
        router: SendRouterInput,
        localizationManager: LocalizationManagerProtocol,
        viewModelFactory: SendViewModelFactoryProtocol,
        dataValidatingFactory: SendDataValidatingFactory,
        logger: LoggerProtocol? = nil,
        wallet: MetaAccountModel,
        initialData: SendFlowInitialData
    ) {
        self.interactor = interactor
        self.router = router
        self.viewModelFactory = viewModelFactory
        self.dataValidatingFactory = dataValidatingFactory
        self.logger = logger
        self.wallet = wallet
        self.initialData = initialData

        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func resetAssetState() {
        validationId = UUID()
        assetAccountInfo = .none
        balance = nil
        utilityBalance = nil
        frozenBalance = nil
        minimumBalance = nil
        eqUilibriumTotalBalance = nil
        inputResult = nil
        fee = nil
        feeViewModel = nil
        tip = nil
        tipValue = nil
        bokoloSwapValues = nil
        sendAllEnabled = false
        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceive(assetBalanceViewModel: nil)
            self?.view?.didReceive(feeViewModel: nil)
            self?.view?.didReceive(tipViewModel: nil)
            self?.view?.switchEnableSendAllState(enabled: false)
        }
    }

    func checkSendAllVisibility() {
        let visible = minimumBalance.map { $0 > BigUInt.zero && freeBalance > 0 && selectedChainAsset?.isUtility == true }
        view?.switchEnableSendAllVisibility(isVisible: visible == true)
    }
}

// MARK: - Balance and asset presentation

extension SendPresenter {
    private func buildBalanceViewModelFactory(
        wallet: MetaAccountModel,
        for chainAsset: ChainAsset?
    ) -> BalanceViewModelFactoryProtocol? {
        guard let chainAsset = chainAsset else {
            return nil
        }

        if let factory = balanceViewModelFactoryByAsset[chainAsset.identifier] {
            return factory
        }

        let assetInfo = chainAsset.asset
            .displayInfo(with: chainAsset.chain.icon)
        let balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: assetInfo,
            selectedMetaAccount: wallet
        )

        balanceViewModelFactoryByAsset[chainAsset.identifier] = balanceViewModelFactory
        return balanceViewModelFactory
    }

    func provideAssetVewModel() {
        guard let chainAsset = selectedChainAsset, case .value = assetAccountInfo else { return }
        let priceData = chainAsset.asset.getPrice(for: wallet.selectedCurrency)
        let balanceViewModelFactory = buildBalanceViewModelFactory(wallet: wallet, for: chainAsset)
        let inputAmount = inputResult?.absoluteValue(from: balanceMinusFeeAndTip) ?? 0.0

        let viewModel = balanceViewModelFactory?.createAssetBalanceViewModel(
            inputAmount,
            balance: freeBalance,
            priceData: priceData,
            selectable: initialData.selectableAsset
        ).value(for: selectedLocale)

        DispatchQueue.main.async {
            self.view?.didReceive(assetBalanceViewModel: viewModel)
        }

        let fullAmount = inputResult?.absoluteValue(from: fullAmount) ?? .zero
        interactor.calculateEquilibriumBalance(chainAsset: chainAsset, amount: fullAmount)
    }

    func provideTipViewModel() {
        guard let chainAsset = selectedChainAsset,
              let utilityAsset = interactor.getFeePaymentChainAsset(for: selectedChainAsset),
              let balanceViewModelFactory = buildBalanceViewModelFactory(wallet: wallet, for: utilityAsset)
        else { return }

        let priceData = chainAsset.asset.getPrice(for: wallet.selectedCurrency)
        let viewModel = tip
            .map { balanceViewModelFactory
                .balanceFromPrice(
                    $0,
                    priceData: priceData,
                    usageCase: .detailsCrypto
                )
            }?.value(for: selectedLocale)
        let tipViewModel = TipViewModel(
            balanceViewModel: viewModel,
            tipRequired: utilityAsset.chain.isTipRequired
        )
        DispatchQueue.main.async {
            self.view?.didReceive(tipViewModel: tipViewModel)
        }
    }

    func handleFeeReceived() {
        if selectedChainAsset?.isBokolo == true {
            checkXorFeePaymentPossibles()
        } else {
            provideFeeViewModel()
        }
    }

    func provideFeeViewModel(checkBokolo _: Bool = true) {
        guard
            let utilityAsset = interactor.getFeePaymentChainAsset(for: selectedChainAsset),
            let balanceViewModelFactory = buildBalanceViewModelFactory(wallet: wallet, for: utilityAsset)
        else { return }

        let priceData = utilityAsset.asset.getPrice(for: wallet.selectedCurrency)
        let viewModel = fee
            .map { balanceViewModelFactory.balanceFromPrice($0, priceData: priceData, usageCase: .detailsCrypto) }?
            .value(for: selectedLocale)

        DispatchQueue.main.async {
            self.view?.didReceive(feeViewModel: viewModel)
        }
        feeViewModel = viewModel
    }

    func provideInputViewModel() {
        guard let chainAsset = selectedChainAsset else { return }

        let balanceViewModelFactory = buildBalanceViewModelFactory(wallet: wallet, for: chainAsset)

        let available: Decimal
        if chainAsset.isBokolo {
            available = (balance ?? .zero) - (bokoloSwapValues?.fee ?? .zero)
        } else {
            available = balanceMinusFeeAndTip
        }
        let inputAmount = inputResult?.absoluteValue(from: available)

        let inputViewModel = balanceViewModelFactory?.createBalanceInputViewModel(inputAmount)
            .value(for: selectedLocale)

        DispatchQueue.main.async {
            self.view?.didReceive(amountInputViewModel: inputViewModel)
            let isVisible = chainAsset.chain.externalApi?.history != nil
            self.view?.setHistoryButton(isVisible: isVisible)
        }
    }

    func provideNetworkViewModel(for chain: ChainModel, canEdit: Bool) {
        let viewModel = viewModelFactory.buildNetworkViewModel(chain: chain, canEdit: canEdit)
        DispatchQueue.main.async {
            self.view?.didReceive(selectNetworkViewModel: viewModel)
        }
    }
}

// MARK: - Recipient selection and validation

extension SendPresenter {
    func refreshFee(for chainAsset: ChainAsset, address: String?) {
        switch initialData {
        case .bokoloCash:
            guard let transfer = prepareXorlessTransfer() else {
                return
            }
            interactor.didReceive(xorlessTransfer: transfer)
        case .address, .chainAsset, .soraMainnet:
            if selectedChainAsset?.isBokolo == true {
                guard let transfer = prepareXorlessTransfer() else {
                    return
                }
                interactor.didReceive(xorlessTransfer: transfer)
                return
            }
            let inputAmount = inputResult?.absoluteValue(from: balanceMinusFeeAndTip) ?? 0
            guard let amount = inputAmount.toSubstrateAmount(
                precision: Int16(chainAsset.asset.precision)
            ) else {
                return
            }

            DispatchQueue.main.async { [weak self] in
                self?.view?.didStartFeeCalculation()
            }

            fee = nil
            provideFeeViewModel()
            interactor.estimateFee(for: amount, tip: tipValue, for: address, chainAsset: chainAsset)
        }
    }

    func handle(newAddress: String) {
        if let chainAsset = selectedChainAsset {
            let accountScoreViewModel = viewModelFactory.buildAccountScoreViewModel(address: newAddress, chain: chainAsset.chain)
            DispatchQueue.main.async {
                self.view?.didReceive(accountScoreViewModel: accountScoreViewModel)
            }
        }

        recipientAddress = newAddress
        scamInfo = nil
        fee = nil
        provideFeeViewModel()
        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceive(scamInfo: nil)
        }
        guard let chainAsset = selectedChainAsset else { return }
        let viewModel = viewModelFactory.buildRecipientViewModel(
            address: newAddress,
            isValid: interactor.validate(address: newAddress, for: chainAsset.chain).isValid,
            canEditing: true
        )

        DispatchQueue.main.async {
            self.view?.didReceive(viewModel: viewModel)
        }

        guard newAddress.isNotEmpty else { return }
        interactor.updateSubscriptions(for: chainAsset)
        interactor.fetchScamInfo(for: newAddress, chain: chainAsset.chain)
    }

    func handle(selectedChain: ChainModel?) {
        self.selectedChain = selectedChain
        switch state {
        case .initialSelection:
            if let chain = selectedChain {
                defineOrSelectAsset(for: chain)
            }
            state = .normal
        case .normal:
            let optionalAsset: AssetModel? = selectedAsset ?? selectedChainAsset?.asset
            if
                let selectedChain = selectedChain,
                let selectedAsset = optionalAsset,
                let selectedChainAsset = selectedChain.chainAssets.first(where: {
                    $0.asset.symbol.lowercased() == selectedAsset.symbol.lowercased()
                }) {
                self.selectedChainAsset = selectedChainAsset
                handle(selectedChainAsset: selectedChainAsset)
            }
        }
        if selectedChainAsset == nil {
            router.dismiss(view: view)
        }
    }

    func handle(selectedChainAsset: ChainAsset) {
        fee = nil
        provideNetworkViewModel(for: selectedChainAsset.chain, canEdit: true)
        provideAssetVewModel()
        provideInputViewModel()
        if let recipientAddress = recipientAddress {
            handle(newAddress: recipientAddress)
        } else {
            interactor.updateSubscriptions(for: selectedChainAsset)
        }
    }

    func defineOrSelectAsset(for chain: ChainModel) {
        if chain.chainAssets.count == 1,
           let selectedChainAsset = chain.chainAssets.first {
            self.selectedChainAsset = selectedChainAsset
            handle(selectedChainAsset: selectedChainAsset)
        } else {
            router.showSelectAsset(
                from: view,
                wallet: wallet,
                selectedAssetId: nil,
                chainAssets: chain.chainAssets,
                output: self
            )
        }
    }

    private func showInvalidAddressAlert() {
        router.present(
            message: R.string.localizable.errorInvalidAddress(preferredLanguages: selectedLocale.rLanguages),
            title: R.string.localizable.commonWarning(preferredLanguages: selectedLocale.rLanguages),
            closeAction: R.string.localizable.commonClose(preferredLanguages: selectedLocale.rLanguages),
            from: view
        )
    }

    private func showPossibleChainsAlert(_ possibleChains: [ChainModel]) {
        let action = SheetAlertPresentableAction(
            title: R.string.localizable.commonSelectNetwork(preferredLanguages: selectedLocale.rLanguages)
        ) { [weak self] in
            guard let strongSelf = self else { return }
            strongSelf.router.showSelectNetwork(
                from: strongSelf.view,
                wallet: strongSelf.wallet,
                selectedChainId: nil,
                chainModels: possibleChains,
                delegate: strongSelf
            )
        }
        router.present(
            message: R.string.localizable.errorInvalidAddress(preferredLanguages: selectedLocale.rLanguages),
            title: R.string.localizable.commonWarning(preferredLanguages: selectedLocale.rLanguages),
            closeAction: R.string.localizable.commonClose(preferredLanguages: selectedLocale.rLanguages),
            from: view,
            actions: [action]
        )
    }

    private func showSameAddressAlert(_ address: String, successCompletion: @escaping (String) -> Void) {
        let action = SheetAlertPresentableAction(
            title: R.string.localizable.commonProceed(preferredLanguages: selectedLocale.rLanguages)
        ) {
            successCompletion(address)
        }
        router.present(
            message: R.string.localizable
                .sameAddressTransferWarningMessage(preferredLanguages: selectedLocale.rLanguages),
            title: R.string.localizable.commonWarning(preferredLanguages: selectedLocale.rLanguages),
            closeAction: R.string.localizable.commonCancel(preferredLanguages: selectedLocale.rLanguages),
            from: view,
            actions: [action]
        )
    }

    func showIncorrectAddressAlert() {
        let dissmissAction = SheetAlertPresentableAction(
            title: R.string.localizable.commonClose(preferredLanguages: selectedLocale.rLanguages)
        ) { [weak self] in
            self?.router.dismiss(view: self?.view)
        }
        let alertViewModel = SheetAlertPresentableViewModel(
            title: R.string.localizable.commonWarning(preferredLanguages: selectedLocale.rLanguages),
            message: R.string.localizable.errorInvalidAddress(preferredLanguages: selectedLocale.rLanguages),
            actions: [dissmissAction],
            closeAction: nil,
            dismissCompletion: { [weak self] in
                self?.router.dismiss(view: self?.view)
            }
        )
        router.present(viewModel: alertViewModel, from: view)
    }

    private func showUnsupportedAssetAlert() {
        let dissmissAction = SheetAlertPresentableAction(
            title: R.string.localizable.commonClose(preferredLanguages: selectedLocale.rLanguages)
        ) { [weak self] in
            self?.router.dismiss(view: self?.view)
        }
        let assetManagementAction = SheetAlertPresentableAction(
            title: R.string.localizable.walletManageAssets(preferredLanguages: selectedLocale.rLanguages),
            style: .pinkBackgroundWhiteText
        ) { [weak self] in
            guard let self else { return }
            self.router.showManageAsset(from: self.view, wallet: self.wallet)
        }
        let alertViewModel = SheetAlertPresentableViewModel(
            title: R.string.localizable.commonActionReceive(preferredLanguages: selectedLocale.rLanguages),
            message: R.string.localizable.errorScanQrDisabledAsset(preferredLanguages: selectedLocale.rLanguages),
            actions: [assetManagementAction, dissmissAction],
            closeAction: nil,
            dismissCompletion: { [weak self] in
                self?.router.dismiss(view: self?.view)
            }
        )
        router.present(viewModel: alertViewModel, from: view)
    }

    func validateAddress(with chainAsset: ChainAsset, successCompletion: @escaping (String) -> Void) {
        switch interactor.validate(address: recipientAddress, for: chainAsset.chain) {
        case let .valid(address):
            successCompletion(address)
        case let .invalid(address):
            guard let address = address else {
                showInvalidAddressAlert()
                return
            }
            Task {
                let possibleChains = await interactor.getPossibleChains(for: address)
                await MainActor.run {
                    guard let possibleChains = possibleChains, possibleChains.isNotEmpty else {
                        showInvalidAddressAlert()
                        return
                    }

                    showPossibleChainsAlert(possibleChains)
                }
            }
        case let .sameAddress(address):
            showSameAddressAlert(address, successCompletion: successCompletion)
        }
    }
}

// MARK: - Transfer validation

extension SendPresenter {
    func validateInputData(
        with address: String,
        chainAsset: ChainAsset,
        validationCase: ValidationCase
    ) {
        let validationId = UUID()
        self.validationId = validationId
        let sendAmountDecimal = inputResult?.absoluteValue(from: balanceMinusFeeAndTip)
        let spendingValue = (sendAmountDecimal ?? 0) + (fee ?? 0) + (tip ?? 0)

        let balanceType: BalanceType = !chainAsset.isUtility ?
            .orml(balance: balance, utilityBalance: utilityBalance) : .utility(balance: utilityBalance)
        var minimumBalanceDecimal: Decimal?
        if let minBalance = minimumBalance {
            let feePaymentChainAsset = interactor.getFeePaymentChainAsset(for: selectedChainAsset).or(chainAsset)

            let precision = feePaymentChainAsset.asset.precision
            minimumBalanceDecimal = Decimal.fromSubstrateAmount(
                minBalance,
                precision: Int16(precision)
            )
        } else if chainAsset.chain.isEthereum {
            minimumBalanceDecimal = .zero
        }

        let spending: Decimal
        if chainAsset.isUtility {
            spending = spendingValue
        } else {
            spending = fee.or(.zero)
        }

        var validators: [DataValidating?]
        switch validationCase {
        case .validateAmount:
            validators = [minimumBalance != nil ? dataValidatingFactory.exsitentialDepositIsNotViolated(
                spending: spending,
                balance: eqUilibriumTotalBalance ?? utilityBalance.or(.zero),
                minimumBalance: minimumBalanceDecimal.or(.zero),
                chainAsset: chainAsset,
                locale: selectedLocale,
                sendAllEnabled: sendAllEnabled,
                proceedAction: { [weak self] in
                    guard let self, self.validationId == validationId else { return }
                    self.sendAllEnabled = true
                    self.view?.switchEnableSendAllState(enabled: self.sendAllEnabled)
                },
                setMaxAction: { [weak self] in
                    guard let self, self.validationId == validationId else { return }
                    self.sendAllEnabled = true
                    self.view?.switchEnableSendAllState(enabled: true)
                    self.selectAmountPercentage(1, validate: false)
                },
                cancelAction: { [weak self] in
                    guard let self, self.validationId == validationId else { return }
                    self.sendAllEnabled = false
                    self.view?.switchEnableSendAllState(enabled: false)
                    self.selectAmountPercentage(0, validate: false)
                }
            ) : nil]
        case .validateAll:
            validators = [
                dataValidatingFactory.has(fee: fee, locale: selectedLocale, onError: { [weak self] in
                    self?.refreshFee(for: chainAsset, address: address)
                }),
                dataValidatingFactory.canPayFeeAndAmount(
                    balanceType: balanceType,
                    feeAndTip: (fee ?? 0) + (tip ?? 0),
                    sendAmount: sendAmountDecimal,
                    locale: selectedLocale
                ),
                dataValidatingFactory.exsitentialDepositIsNotViolated(
                    spending: spending,
                    balance: eqUilibriumTotalBalance ?? utilityBalance.or(.zero),
                    minimumBalance: minimumBalanceDecimal.or(.zero),
                    chainAsset: chainAsset,
                    locale: selectedLocale,
                    sendAllEnabled: sendAllEnabled,
                    proceedAction: { [weak self] in
                        guard let self, self.validationId == validationId else { return }
                        self.sendAllEnabled = true
                        self.view?.switchEnableSendAllState(enabled: true)
                    },
                    setMaxAction: { [weak self] in
                        guard let self, self.validationId == validationId else { return }
                        self.sendAllEnabled = true
                        self.view?.switchEnableSendAllState(enabled: true)
                        self.selectAmountPercentage(1)
                    },
                    cancelAction: { [weak self] in
                        guard let self, self.validationId == validationId else { return }
                        self.sendAllEnabled = false
                        self.view?.switchEnableSendAllState(enabled: false)
                        self.selectAmountPercentage(0)
                    }
                )
            ]
        }
        DataValidationRunner(validators: validators.compactMap { $0 }).runValidation { [weak self] in
            guard let self, self.validationId == validationId else { return }
            self.completeValidation(validationCase, sendAmount: sendAmountDecimal, address: address, chainAsset: chainAsset)
        }
    }

    private func completeValidation(
        _ validationCase: ValidationCase, sendAmount: Decimal?, address: String, chainAsset: ChainAsset
    ) {
        switch validationCase {
        case let .validateAmount(handler):
            handler()
        case .validateAll:
            guard
                let amount = sendAmount?.toSubstrateAmount(precision: Int16(chainAsset.asset.precision)),
                amount > 0
            else { return }
            // SSF ChainOptions no longer includes .checkAppId; appId is not used
            let appId: BigUInt? = nil

            let transfer = Transfer(
                chainAsset: chainAsset,
                amount: amount,
                receiver: address,
                tip: tipValue,
                appId: appId
            )
            router.presentConfirm(
                from: view,
                wallet: wallet,
                chainAsset: chainAsset,
                call: .transfer(transfer),
                scamInfo: scamInfo,
                feeViewModel: feeViewModel
            )
        }
    }

    func validateXorlessTransfer() {
        guard
            let bokoloChainAsset = selectedChainAsset,
            let xorBalance = utilityBalance,
            let bokoloBalance = balance
        else {
            return
        }

        var sendAmountDecimal = inputResult?.absoluteValue(from: bokoloBalance)
        var balanceType: BalanceType
        var feeAndTip: Decimal
        var feeForValidation: Decimal?
        if let xorFee = fee, xorBalance > xorFee {
            balanceType = .orml(balance: bokoloBalance, utilityBalance: xorBalance)
            feeAndTip = xorFee
            feeForValidation = fee
        } else {
            balanceType = .utility(balance: bokoloBalance)
            feeAndTip = bokoloSwapValues?.fee ?? .zero
            sendAmountDecimal = (sendAmountDecimal ?? .zero) - (bokoloSwapValues?.fee ?? .zero)
            feeForValidation = bokoloSwapValues?.fee
        }

        DataValidationRunner(validators: [
            dataValidatingFactory.has(fee: feeForValidation, locale: selectedLocale, onError: { [weak self] in
                guard let transfer = self?.prepareXorlessTransfer() else {
                    return
                }
                self?.interactor.didReceive(xorlessTransfer: transfer)
            }),
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: balanceType,
                feeAndTip: feeAndTip,
                sendAmount: sendAmountDecimal,
                locale: selectedLocale
            )
        ]).runValidation { [weak self] in
            guard
                let strongSelf = self,
                let transfer = strongSelf.prepareXorlessTransfer()
            else { return }

            strongSelf.router.presentConfirm(
                from: strongSelf.view,
                wallet: strongSelf.wallet,
                chainAsset: bokoloChainAsset,
                call: .xorlessTransfer(transfer),
                scamInfo: nil,
                feeViewModel: strongSelf.feeViewModel
            )
        }
    }
}

// MARK: - Bokolo and XOR-less transfers

extension SendPresenter {
    private func provideBokoloFeeViewModel(for chainAsset: ChainAsset) {
        guard let balanceViewModelFactory = buildBalanceViewModelFactory(wallet: wallet, for: chainAsset) else { return }

        let priceData = chainAsset.asset.getPrice(for: wallet.selectedCurrency)
        let viewModel = bokoloSwapValues?.fee
            .map { balanceViewModelFactory.balanceFromPrice($0, priceData: priceData, usageCase: .detailsCrypto) }?
            .value(for: selectedLocale)

        view?.didReceive(feeViewModel: viewModel)
        feeViewModel = viewModel
    }

    // MARK: - QR handlers

    func handleSora(qrInfo: SoraQRInfo) {
        recipientAddress = qrInfo.address
        Task {
            let possibleChains = await self.interactor.getPossibleChains(for: qrInfo.address)
            let chainAsset = possibleChains?
                .first(where: { $0.isSora })?.chainAssets
                .first(where: { $0.asset.currencyId == qrInfo.assetId })

            guard let qrChainAsset = chainAsset else {
                showUnsupportedAssetAlert()
                return
            }

            selectedChainAsset = qrChainAsset

            var isUserInteractiveAmount = true
            if let qrAmount = Decimal(string: qrInfo.amount ?? "") {
                inputResult = .absolute(qrAmount)
                isUserInteractiveAmount = false
            }

            let viewModel = viewModelFactory.buildRecipientViewModel(
                address: qrInfo.address,
                isValid: true,
                canEditing: false
            )

            interactor.updateSubscriptions(for: qrChainAsset)
            await MainActor.run { [isUserInteractiveAmount] in
                view?.didReceive(viewModel: viewModel)
                provideInputViewModel()
                provideNetworkViewModel(for: qrChainAsset.chain, canEdit: false)
                view?.didBlockUserInteractive(isUserInteractiveAmount: isUserInteractiveAmount)
            }
        }
    }

    func handleBokoloCash(qrInfo: BokoloCashQRInfo) {
        recipientAddress = BokoloConstants.bokoloCasheBridgeAddress
        Task {
            let possibleChains = await self.interactor.getPossibleChains(for: BokoloConstants.bokoloCasheBridgeAddress)
            #if F_DEV
                let chainAsset = possibleChains?
                    .first(where: { chain in
                        switch chain.knownChainEquivalent {
                        case .soraTest: return true
                        default: return false
                        }
                    })?.chainAssets
                    .first(where: { $0.asset.currencyId == BokoloConstants.bokoloCashAssetCurrencyId })

            #else
                let chainAsset = possibleChains?
                    .first(where: { chain in
                        switch chain.knownChainEquivalent {
                        case .soraMain: return true
                        default: return false
                        }
                    })?.chainAssets
                    .first(where: { $0.asset.currencyId == BokoloConstants.bokoloCashAssetCurrencyId })
            #endif

            guard
                let qrChainAsset = chainAsset,
                let bokoloCashId = qrInfo.address.data(using: .utf8)
            else {
                showUnsupportedAssetAlert()
                return
            }

            selectedChainAsset = qrChainAsset

            var isUserInteractiveAmount = true
            if var qrAmount = Decimal(string: qrInfo.transactionAmount ?? ""), qrAmount != .zero {
                var drounded = Decimal()
                NSDecimalRound(&drounded, &qrAmount, 2, .plain)
                inputResult = .absolute(qrAmount)
                isUserInteractiveAmount = false
            }

            let viewModel = viewModelFactory.buildRecipientViewModel(
                address: qrInfo.address,
                isValid: true,
                canEditing: false
            )

            interactor.updateSubscriptions(for: qrChainAsset)
            self.bokoloCashId = bokoloCashId
            await MainActor.run { [isUserInteractiveAmount] in
                view?.didReceive(viewModel: viewModel)
                provideInputViewModel()
                let networkViewModel = SelectNetworkViewModel(
                    chainName: "Bokolo cash",
                    iconViewModel: BundleImageViewModel(image: R.image.bokolocash()),
                    canEdit: false
                )
                view?.didReceive(selectNetworkViewModel: networkViewModel)
                view?.didBlockUserInteractive(isUserInteractiveAmount: isUserInteractiveAmount)
            }
        }
    }

    private func prepareXorlessTransfer() -> XorlessTransfer? {
        do {
            guard let selectedChainAsset = selectedChainAsset else {
                throw ConvenienceError(error: "Can't prepare xorless transfer")
            }

            let receiver: Data
            if case .bokoloCash = initialData {
                receiver = try AddressFactory.accountId(
                    from: BokoloConstants.bokoloCasheBridgeAddress,
                    chain: selectedChainAsset.chain
                )
            } else if let recipientAddress = recipientAddress {
                receiver = try AddressFactory.accountId(from: recipientAddress, chain: selectedChainAsset.chain)
            } else {
                receiver = AddressFactory.randomAccountId(for: selectedChainAsset.chain)
            }
            let filterMode: PolkaswapLiquidityFilterMode = .disabled
            let maxAmountIn = ((bokoloSwapValues?.fee ?? .zero) * 1.5).toSubstrateAmount(precision: Int16(selectedChainAsset.asset.precision))

            let available = (balance ?? .zero) - (bokoloSwapValues?.fee ?? .zero)
            let amount = inputResult?
                .absoluteValue(from: available)
                .toSubstrateAmount(precision: Int16(selectedChainAsset.asset.precision))
                ?? .zero
            let fee = fee?.toSubstrateAmount(precision: Int16(selectedChainAsset.asset.precision)) ?? .zero
            let feeReserve = BigUInt(10_000_000_000_000_000)

            let dexId = String(bokoloSwapValues?.swap.dexId ?? 0)
            return XorlessTransfer(
                dexId: dexId,
                assetId: SoraAssetId(wrappedValue: BokoloConstants.bokoloCashAssetCurrencyId),
                receiver: receiver,
                amount: amount,
                desiredXorAmount: fee + feeReserve,
                maxAmountIn: maxAmountIn ?? .zero,
                selectedSourceTypes: [],
                filterMode: PolkaswapCallFilterModeType(wrappedName: filterMode.code, wrappedValue: nil),
                additionalData: bokoloCashId ?? Data()
            )
        } catch {
            logger?.customError(error)
            return nil
        }
    }

    func checkXorFeePaymentPossibles() {
        guard
            let xorBalance = utilityBalance,
            let xorFee = fee
        else {
            DispatchQueue.main.async { [weak self] in
                self?.view?.didReceive(feeViewModel: nil)
            }
            return
        }

        if xorBalance > xorFee {
            provideFeeViewModel()
        } else {
            Task {
                guard
                    let bokoloChainAsset = selectedChainAsset,
                    let xorChainAsset = interactor.getFeePaymentChainAsset(for: bokoloChainAsset),
                    let feeValue = xorFee.toSubstrateAmount(precision: Int16(xorChainAsset.asset.precision)),
                    let bokoloSwap = try await interactor.convert(
                        chainAsset: xorChainAsset,
                        toChainAsset: bokoloChainAsset,
                        amount: feeValue
                    ) else {
                    return
                }
                let bokoloAmount = BigUInt(bokoloSwap.amount) ?? .zero
                let bokoloFee = Decimal.fromSubstrateAmount(bokoloAmount, precision: Int16(bokoloChainAsset.asset.precision))
                bokoloSwapValues = (bokoloSwap, bokoloFee)
                await MainActor.run {
                    provideBokoloFeeViewModel(for: bokoloChainAsset)
                }
            }
        }
    }
}

// MARK: - SendViewOutput
