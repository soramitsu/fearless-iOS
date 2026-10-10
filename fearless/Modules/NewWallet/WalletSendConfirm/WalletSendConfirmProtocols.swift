import BigInt
import Foundation
import SSFModels

protocol WalletSendConfirmViewProtocol: ControllerBackedProtocol, LoadableViewProtocol {
    func didReceive(state: WalletSendConfirmViewState)
    func didReceive(isLoading: Bool)
}

protocol WalletSendConfirmPresenterProtocol: AnyObject {
    func setup()
    func didTapConfirmButton()
    func didTapBackButton()
    func didTapScamWarningButton()
}

protocol WalletSendConfirmInteractorInputProtocol: AnyObject {
    var dependencyContainer: SendDepencyContainer { get }

    func setup()
    func submitExtrinsic()
    func getFeePaymentChainAsset(for chainAsset: ChainAsset?) -> ChainAsset?
    func fetchEquilibriumTotalBalance(chainAsset: ChainAsset, amount: Decimal)
    func provideConstants()
    func confirmFeePresentation(fee: BigUInt, completion: @escaping (Bool) -> Void)
    func acknowledgeSubmittedTransfer(
        hash: String,
        recoveredIdentity: TonTransferIntentIdentity?,
        completion: @escaping (Bool) -> Void
    )
    func refreshFee()
}

/// Production success routing invokes the callback only after the all-done controller has
/// actually been presented. TON keeps its confirmed tombstone until this receipt boundary.
protocol WalletSendConfirmCompletionPresenting: AnyObject {
    func completeAfterPresentation(
        on view: ControllerBackedProtocol?,
        title: String,
        chainAsset: ChainAsset,
        completion: @escaping () -> Void
    )
}

protocol WalletSendConfirmInteractorOutputProtocol: AnyObject {
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset)
    func didReceiveMinimumBalance(result: Result<BigUInt, Error>)
    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>)
    func didReceive(eqTotalBalance: Decimal)
    func didTransfer(result: Result<String, Error>)
}

protocol WalletSendConfirmWireframeProtocol:
    ErrorPresentable,
    BaseErrorPresentable,
    ModalAlertPresenting,
    SheetAlertPresentable,
    SendUnavailableReceivePresenting {
    func close(view: ControllerBackedProtocol?)
    func finish(view: ControllerBackedProtocol?)
    func complete(
        on view: ControllerBackedProtocol?,
        title: String,
        chainAsset: ChainAsset
    )
}
