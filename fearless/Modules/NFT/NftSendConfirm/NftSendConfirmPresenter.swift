import Foundation
import UIKit
import SoraFoundation
import SSFModels
import BigInt

final class NftSendConfirmPresenter {
    // MARK: Private properties

    private weak var view: NftSendConfirmViewInput?
    private let router: NftSendConfirmRouterInput
    private let interactor: NftSendConfirmInteractorInput
    private let scamInfo: ScamInfo?
    private let receiverAddress: String
    private let wallet: MetaAccountModel
    private let accountViewModelFactory: AccountViewModelFactoryProtocol
    private let dataValidatingFactory: SendDataValidatingFactory
    private let nft: NFT
    private var fee: Decimal?
    private let logger: LoggerProtocol?
    private let nftViewModelFactory: NftSendConfirmViewModelFactoryProtocol
    private let submissionAuthorizer: SubmissionAuthorizing
    private var balance: Decimal?
    private var priceData: PriceData?
    private let pasteboard: PasteboardStringAccessing
    /// "Cancel earlier payment", offered when the interactor can cancel.
    private lazy var earlierPaymentCancelFlow: EvmEarlierPaymentCancelFlow? = {
        guard nft.chain.isEthereum, let canceller = interactor as? EvmEarlierPaymentCancelInteracting else {
            return nil
        }
        return EvmEarlierPaymentCancelFlow(
            canceller: canceller,
            authorizer: submissionAuthorizer,
            pasteboard: pasteboard
        )
    }()

    // MARK: - Constructors

    init(
        interactor: NftSendConfirmInteractorInput,
        router: NftSendConfirmRouterInput,
        localizationManager: LocalizationManagerProtocol,
        scamInfo: ScamInfo?,
        receiverAddress: String,
        wallet: MetaAccountModel,
        accountViewModelFactory: AccountViewModelFactoryProtocol,
        nft: NFT,
        logger: LoggerProtocol?,
        nftViewModelFactory: NftSendConfirmViewModelFactoryProtocol,
        dataValidatingFactory: SendDataValidatingFactory,
        submissionAuthorizer: SubmissionAuthorizing = SubmissionAuthorizer(),
        pasteboard: PasteboardStringAccessing = UIPasteboard.general
    ) {
        self.submissionAuthorizer = submissionAuthorizer
        self.pasteboard = pasteboard
        self.interactor = interactor
        self.router = router
        self.scamInfo = scamInfo
        self.receiverAddress = receiverAddress
        self.wallet = wallet
        self.nft = nft
        self.accountViewModelFactory = accountViewModelFactory
        self.logger = logger
        self.nftViewModelFactory = nftViewModelFactory
        self.dataValidatingFactory = dataValidatingFactory
        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func provideNftViewModel() {
        let viewModel = nftViewModelFactory.buildViewModel(nft: nft)
        view?.didReceive(nftViewModel: viewModel)
    }

    private func provideReceiverAccountViewModel() {
        let title = R.string.localizable
            .walletSendReceiverTitle(preferredLanguages: selectedLocale.rLanguages)

        let viewModel = accountViewModelFactory.buildViewModel(
            title: title,
            address: receiverAddress,
            locale: selectedLocale
        )

        view?.didReceive(receiverViewModel: viewModel)
    }

    private func provideSenderAccountViewModel() {
        guard let accountId = wallet.fetch(for: nft.chain.accountRequest())?.accountId,
              let senderAddress = try? AddressFactory.address(for: accountId, chain: nft.chain)
        else {
            return
        }

        let viewModel = accountViewModelFactory.buildViewModel(
            title: wallet.name,
            address: senderAddress,
            locale: selectedLocale
        )

        view?.didReceive(senderViewModel: viewModel)
    }

    private func provideFeeViewModel() {
        guard
            let utilityAsset = nft.chain.utilityChainAssets().first,
            let balanceViewModelFactory = buildBalanceViewModelFactory(wallet: wallet, for: utilityAsset)
        else { return }
        let viewModel = fee
            .map { balanceViewModelFactory.balanceFromPrice($0, priceData: priceData, usageCase: .detailsCrypto) }?
            .value(for: selectedLocale)

        view?.didReceive(feeViewModel: viewModel)
    }

    private func buildBalanceViewModelFactory(
        wallet: MetaAccountModel,
        for chainAsset: ChainAsset?
    ) -> BalanceViewModelFactoryProtocol? {
        guard let chainAsset = chainAsset else {
            return nil
        }
        let assetInfo = chainAsset.asset
            .displayInfo(with: chainAsset.chain.icon)
        let balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: assetInfo,
            selectedMetaAccount: wallet
        )
        return balanceViewModelFactory
    }
}

// MARK: - NftSendConfirmViewOutput

extension NftSendConfirmPresenter: NftSendConfirmViewOutput {
    func didLoad(view: NftSendConfirmViewInput) {
        self.view = view
        interactor.setup(with: self)

        provideSenderAccountViewModel()
        provideReceiverAccountViewModel()
        provideNftViewModel()

        interactor.estimateFee(for: nft, address: receiverAddress)
    }

    func didBackButtonTapped() {
        router.dismiss(view: view)
    }

    func didConfirmButtonTapped() {
        DataValidationRunner(validators: [
            dataValidatingFactory.has(fee: fee, locale: selectedLocale, onError: {}),
            dataValidatingFactory.canPayFeeAndAmount(
                balanceType: .utility(balance: balance),
                feeAndTip: fee ?? 0,
                sendAmount: 0,
                locale: selectedLocale
            )

        ]).runValidation { [weak self] in
            guard let self = self else { return }
            self.submissionAuthorizer.performAuthorized(from: self.view) { [weak self] in
                guard let strongSelf = self else { return }
                strongSelf.view?.didStartLoading()
                strongSelf.interactor.submitExtrinsic(
                    nft: strongSelf.nft,
                    receiverAddress: strongSelf.receiverAddress
                )
            }
        }
    }
}

// MARK: - NftSendConfirmInteractorOutput

extension NftSendConfirmPresenter: NftSendConfirmInteractorOutput {
    func didTransfer(result: Result<String, Error>) {
        view?.didStopLoading()

        guard let view = view else {
            return
        }

        switch result {
        case let .success(hash):
            if let chainAsset = nft.chain.utilityChainAssets().first {
                router.complete(on: view, title: hash, chainAsset: chainAsset)
            }
        case let .failure(error):
            if let pendingSendError = error as? PendingSendError {
                // The hash of a transfer that may still land, or why nothing was sent: never "failed".
                presentPendingSend(pendingSendError, from: view)
                return
            }
            if !router.present(error: error, from: view, locale: selectedLocale) {
                router.presentExtrinsicFailed(from: view, locale: selectedLocale)
            }
        }
    }

    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        switch result {
        case let .success(dispatchInfo):
            guard let chainAsset = nft.chain.utilityChainAssets().first else { return }
            fee = BigUInt(string: dispatchInfo.fee).map {
                Decimal.fromSubstrateAmount($0, precision: Int16(chainAsset.asset.precision))
            } ?? nil

            provideFeeViewModel()
        case let .failure(error):
            logger?.error("Did receive fee error: \(error)")
        }
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset) {
        switch result {
        case let .success(accountInfo):
            balance = accountInfo.map {
                Decimal.fromSubstrateAmount(
                    $0.data.sendAvailable,
                    precision: Int16(chainAsset.asset.precision)
                )
            } ?? 0.0
        case let .failure(error):
            logger?.error("Did receive account info error: \(error)")
        }
    }
}

// MARK: - Cancel earlier payment

extension NftSendConfirmPresenter {
    /// An unresolved earlier payment can be cancelled from the sheet that explains why nothing was sent.
    private func presentPendingSend(_ error: PendingSendError, from view: ControllerBackedProtocol) {
        var cancelChosen = false
        var leadingActions: [SheetAlertPresentableAction] = []
        if case .priorSendUnresolved = error, earlierPaymentCancelFlow != nil {
            leadingActions.append(EvmEarlierPaymentCancelFlow.offerAction(locale: selectedLocale) {
                cancelChosen = true
            })
        }
        let viewModel = error.sheetViewModel(
            locale: selectedLocale,
            pasteboard: pasteboard,
            leadingActions: leadingActions,
            dismissCompletion: { [weak self] in
                guard cancelChosen else { return }
                self?.startEarlierPaymentCancel()
            }
        )
        router.present(viewModel: viewModel, from: view)
    }

    private func startEarlierPaymentCancel() {
        guard let flow = earlierPaymentCancelFlow else { return }
        flow.start(locale: selectedLocale, presentation: EvmEarlierPaymentCancelFlow.Presentation(
            view: { [weak self] in self?.view },
            present: { [weak self] viewModel in
                guard let self else { return }
                router.present(viewModel: viewModel, from: view)
            },
            presentError: { [weak self] error in
                guard let self, let view else { return }
                if !router.present(error: error, from: view, locale: selectedLocale) {
                    router.presentExtrinsicFailed(from: view, locale: selectedLocale)
                }
            },
            setLoading: { [weak self] loading in
                if loading {
                    self?.view?.didStartLoading()
                } else {
                    self?.view?.didStopLoading()
                }
            },
            formatFee: { [weak self] fee in
                self?.formatEarlierPaymentCancelFee(fee) ?? fee.description
            }
        ))
    }

    /// The cancel's maximum fee in the chain's utility asset.
    private func formatEarlierPaymentCancelFee(_ fee: BigUInt) -> String {
        guard let utilityAsset = nft.chain.utilityChainAssets().first,
              let factory = buildBalanceViewModelFactory(wallet: wallet, for: utilityAsset),
              let amount = Decimal.fromSubstrateAmount(fee, precision: Int16(utilityAsset.asset.precision)) else {
            return fee.description
        }
        return factory.amountFromValue(amount, usageCase: .detailsCrypto).value(for: selectedLocale)
    }
}

// MARK: - Localizable

extension NftSendConfirmPresenter: Localizable {
    func applyLocalization() {}
}

extension NftSendConfirmPresenter: NftSendConfirmModuleInput {}
