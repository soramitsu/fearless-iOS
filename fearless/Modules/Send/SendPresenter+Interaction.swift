import Foundation
import SoraFoundation
import BigInt
import SSFUtils
import SSFModels
import SSFQRService

extension SendPresenter: SendViewOutput {
    func didLoad(view: SendViewInput) {
        self.view = view
        interactor.setup(with: self)

        switch initialData {
        case let .chainAsset(chainAsset):
            selectedChainAsset = chainAsset
            interactor.updateSubscriptions(for: chainAsset)
            provideNetworkViewModel(for: chainAsset.chain, canEdit: true)
            provideInputViewModel()
        case let .address(address):
            recipientAddress = address
            Task {
                let possibleChains = await interactor.getPossibleChains(for: address)
                await MainActor.run {
                    guard possibleChains?.isNotEmpty == true else {
                        showIncorrectAddressAlert()
                        return
                    }
                    let viewModel = viewModelFactory.buildRecipientViewModel(
                        address: address,
                        isValid: true,
                        canEditing: true
                    )
                    view.didReceive(viewModel: viewModel)
                    didReceive(possibleChains: possibleChains)
                }
            }
        case let .soraMainnet(qrInfo):
            handleSora(qrInfo: qrInfo)
        case let .bokoloCash(bokoloCashQRInfo):
            handleBokoloCash(qrInfo: bokoloCashQRInfo)
        }
    }

    func selectAmountPercentage(_ percentage: Float, validate: Bool = true) {
        inputResult = .rate(Decimal(Double(percentage)))
        if let chainAsset = selectedChainAsset, validate {
            validateInputData(
                with: "",
                chainAsset: chainAsset,
                validationCase: .validateAmount(completionHandler: { [weak self] in
                    self?.inputResult = .rate(Decimal(Double(percentage)))
                    self?.provideAssetVewModel()
                    self?.provideInputViewModel()
                })
            )
        }

        provideAssetVewModel()
        provideInputViewModel()
        guard let chainAsset = selectedChainAsset else { return }
        refreshFee(for: chainAsset, address: recipientAddress)
    }

    func updateAmount(_ newValue: Decimal) {
        inputResult = .absolute(newValue)
        if let chainAsset = selectedChainAsset {
            validateInputData(
                with: "",
                chainAsset: chainAsset,
                validationCase: .validateAmount(completionHandler: { [weak self] in
                    self?.provideAssetVewModel()
                })
            )
        }

        provideAssetVewModel()
        guard let chainAsset = selectedChainAsset else { return }
        refreshFee(for: chainAsset, address: recipientAddress)
    }

    func didTapBackButton() {
        router.dismiss(view: view)
    }

    func didTapContinueButton() {
        let validationId = UUID()
        self.validationId = validationId
        guard let chainAsset = selectedChainAsset else { return }
        if chainAsset.isBokolo {
            validateXorlessTransfer()
        } else {
            validateAddress(with: chainAsset) { [weak self] address in
                guard let self, self.validationId == validationId else { return }
                self.validateInputData(
                    with: address,
                    chainAsset: chainAsset,
                    validationCase: .validateAll
                )
            }
        }
    }

    func didTapPasteButton() {
        if let address = UIPasteboard.general.string {
            handle(newAddress: address)
        }
    }

    func didTapScanButton() {
        router.presentScan(from: view, moduleOutput: self)
    }

    func didTapHistoryButton() {
        guard let chainAsset = selectedChainAsset else { return }
        router.presentHistory(from: view, wallet: wallet, chainAsset: chainAsset, moduleOutput: self)
    }

    func didTapSelectAsset() {
        router.showSelectAsset(
            from: view,
            wallet: wallet,
            selectedAssetId: selectedChainAsset?.asset.id,
            chainAssets: nil,
            output: self
        )
    }

    func didTapSelectNetwork() {
        guard let chainAsset = selectedChainAsset else { return }
        interactor.defineAvailableChains(for: chainAsset.asset, wallet: wallet) { [weak self] chains in
            guard let strongSelf = self, let availableChains = chains else { return }
            strongSelf.router.showSelectNetwork(
                from: strongSelf.view,
                wallet: strongSelf.wallet,
                selectedChainId: strongSelf.selectedChainAsset?.chain.chainId,
                chainModels: availableChains,
                delegate: strongSelf
            )
        }
    }

    func searchTextDidChanged(_ text: String) {
        handle(newAddress: text)
    }

    func didSwitchSendAll(_ enabled: Bool) {
        sendAllEnabled = enabled
        selectAmountPercentage(Float(enabled.intValue), validate: false)
    }
}

// MARK: - SendInteractorOutput

extension SendPresenter: SendInteractorOutput {
    func didReceiveAssetAccountInfo(assetAccountInfo: AssetAccountInfo?) {
        self.assetAccountInfo = .value(assetAccountInfo)
        frozenBalance = selectedChainAsset.flatMap { Decimal.fromSubstrateAmount((assetAccountInfo?.locked).or(.zero), precision: Int16($0.asset.precision)) }
        provideAssetVewModel()
    }

    func didReceiveAssetAccountInfoError(error: Error) {
        assetAccountInfo = .value(nil)
        provideAssetVewModel()
        logger?.customError(error)
    }

    func didReceive(scamInfo: ScamInfo?) {
        guard scamInfo == nil || scamInfo?.address == recipientAddress else { return }
        self.scamInfo = scamInfo

        DispatchQueue.main.async { [weak self] in
            self?.view?.didReceive(scamInfo: scamInfo)
        }
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset) {
        switch result {
        case let .success(accountInfo):
            if chainAsset == selectedChainAsset {
                balance = accountInfo.map {
                    Decimal.fromSubstrateAmount(
                        $0.data.sendAvailable,
                        precision: Int16(chainAsset.asset.precision)
                    )
                } ?? 0.0

                if chainAsset.isUtility {
                    utilityBalance = balance
                }
                checkSendAllVisibility()
            } else if let utilityAsset = interactor.getFeePaymentChainAsset(for: selectedChainAsset),
                      utilityAsset == chainAsset {
                utilityBalance = accountInfo.map {
                    Decimal.fromSubstrateAmount(
                        $0.data.sendAvailable,
                        precision: Int16(utilityAsset.asset.precision)
                    )
                } ?? 0
            }
            if selectedChainAsset?.isBokolo == true {
                provideAssetVewModel()
                checkXorFeePaymentPossibles()
            } else {
                provideAssetVewModel()
            }
        case let .failure(error):
            logger?.error("Did receive account info error: \(error)")
        }
    }

    func didReceiveMinimumBalance(result: Result<BigUInt, Error>) {
        switch result {
        case let .success(minimumBalance):
            self.minimumBalance = minimumBalance
            checkSendAllVisibility()
            logger?.info("Did receive minimum balance \(minimumBalance)")
        case let .failure(error):
            minimumBalance = nil
            checkSendAllVisibility()
            logger?.error("Did receive minimum balance error: \(error)")
        }
    }

    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        view?.didStopFeeCalculation()
        switch result {
        case let .success(dispatchInfo):
            guard let chainAsset = selectedChainAsset,
                  let utilityAsset = interactor.getFeePaymentChainAsset(for: chainAsset) else { return }
            fee = BigUInt(string: dispatchInfo.fee).map {
                Decimal.fromSubstrateAmount($0, precision: Int16(utilityAsset.asset.precision))
            } ?? nil

            handleFeeReceived()
            provideAssetVewModel()

            switch inputResult {
            case .rate:
                provideInputViewModel()
            default:
                break
            }
        case let .failure(error):
            fee = nil
            provideFeeViewModel()
            logger?.error("Did receive fee error: \(error)")
        }
    }

    func didReceiveTip(result: Result<BigUInt, Error>) {
        view?.didStopTipCalculation()
        switch result {
        case let .success(tip):
            guard let chainAsset = selectedChainAsset,
                  let utilityAsset = interactor.getFeePaymentChainAsset(for: chainAsset),
                  let address = recipientAddress else { return }
            self.tip = Decimal.fromSubstrateAmount(tip, precision: Int16(utilityAsset.asset.precision))
            tipValue = tip

            provideTipViewModel()
            refreshFee(for: chainAsset, address: address)
        case let .failure(error):
            tip = nil
            tipValue = nil
            provideTipViewModel()
            logger?.error("Did receive tip error: \(error)")
            // Even though no tip received, let's refresh fee, because we didn't load it at start
            guard let chainAsset = selectedChainAsset, let address = recipientAddress else { return }
            refreshFee(for: chainAsset, address: address)
        }
    }

    func didReceive(possibleChains: [ChainModel]?) {
        guard let chains = possibleChains else {
            router.showSelectAsset(
                from: view,
                wallet: wallet,
                selectedAssetId: nil,
                chainAssets: nil,
                output: self
            )
            return
        }
        if chains.count == 1, let selectedChain = chains.first {
            defineOrSelectAsset(for: selectedChain)
        } else {
            state = .initialSelection
            router.showSelectNetwork(
                from: view,
                wallet: wallet,
                selectedChainId: nil,
                chainModels: possibleChains,
                delegate: self
            )
        }
    }

    func didReceive(eqTotalBalance: Decimal) {
        eqUilibriumTotalBalance = eqTotalBalance
    }

    func didReceiveDependencies(for chainAsset: ChainAsset) {
        refreshFee(for: chainAsset, address: recipientAddress)
    }
}

// MARK: - ScanQRModuleOutput

extension SendPresenter: ScanQRModuleOutput {
    func didFinishWith(scanType: QRMatcherType) {
        guard let qrInfo = scanType.qrInfo else {
            return
        }

        initialData = SendFlowInitialData(qrInfoType: qrInfo)
        switch qrInfo {
        case let .bokoloCash(qrInfo):
            handleBokoloCash(qrInfo: qrInfo)
        case let .sora(qrInfo):
            handleSora(qrInfo: qrInfo)
        case let .cex(qrInfo):
            searchTextDidChanged(qrInfo.address)
        }
    }
}

// MARK: - ContactsModuleOutput

extension SendPresenter: ContactsModuleOutput {
    func didSelect(address: String) {
        searchTextDidChanged(address)
    }
}

extension SendPresenter: SendModuleInput {}

// MARK: - SelectAssetModuleOutput

extension SendPresenter: SelectAssetModuleOutput {
    func assetSelection(didCompleteWith chainAsset: ChainAsset?, contextTag _: Int?) {
        selectedAsset = chainAsset?.asset
        if let asset = chainAsset?.asset {
            if let chain = chainAsset?.chain {
                handle(selectedChain: chain)
            } else {
                state = .normal
                interactor.defineAvailableChains(for: asset, wallet: wallet) { [weak self] chains in
                    if let availableChains = chains, let strongSelf = self {
                        if availableChains.count == 1 {
                            self?.handle(selectedChain: availableChains.first)
                        } else {
                            strongSelf.router.showSelectNetwork(
                                from: strongSelf.view,
                                wallet: strongSelf.wallet,
                                selectedChainId: strongSelf.selectedChainAsset?.chain.chainId,
                                chainModels: availableChains,
                                delegate: strongSelf
                            )
                        }
                    }
                }
            }
        } else if selectedChainAsset == nil {
            router.dismiss(view: view)
        }
    }
}

// MARK: - SelectNetworkDelegate

extension SendPresenter: SelectNetworkDelegate {
    func chainSelection(
        view _: SelectNetworkViewInput,
        didCompleteWith chain: ChainModel?,
        contextTag _: Int?
    ) {
        handle(selectedChain: chain)
    }
}

// MARK: - Localizable

extension SendPresenter: Localizable {
    func applyLocalization() {}
}
