import SSFModels
import UIKit
import SoraFoundation
@testable import fearless

final class SendPresenterView: UIViewController, SendViewInput, Localizable {
    private(set) var recipientAddress: String?

    func didReceive(recipientAddress: String) { self.recipientAddress = recipientAddress }

    private(set) var memo: String?
    func didReceive(memo: String?) { self.memo = memo }

    var assetModel: AssetBalanceViewModelProtocol?
    var inputModel: IAmountInputViewModel?
    var network: SelectNetworkViewModel?
    var feeModel: BalanceViewModelProtocol?
    var tipModel: TipViewModel?
    var recipient: RecipientViewModel?
    var scam: ScamInfo?
    var feeStarts = 0
    var feeStops = 0
    var tipStops = 0
    var sendAllVisible = false
    var sendAllEnabled = false
    var historyVisible = false
    var accessoryVisible = false
    func didReceive(assetBalanceViewModel: AssetBalanceViewModelProtocol?) {
        assetModel = assetBalanceViewModel
    }

    func didReceive(amountInputViewModel: IAmountInputViewModel?) {
        inputModel = amountInputViewModel
    }

    func didReceive(selectNetworkViewModel: SelectNetworkViewModel) {
        network = selectNetworkViewModel
    }

    func didReceive(feeViewModel: BalanceViewModelProtocol?) {
        feeModel = feeViewModel
    }

    func didReceive(tipViewModel: TipViewModel?) {
        tipModel = tipViewModel
    }

    func didReceive(scamInfo: ScamInfo?) {
        scam = scamInfo
    }

    func didStartFeeCalculation() {
        feeStarts += 1
    }

    func didStopFeeCalculation() {
        feeStops += 1
    }

    func didStopTipCalculation() {
        tipStops += 1
    }

    func didReceive(viewModel: RecipientViewModel) {
        recipient = viewModel
    }

    func didBlockUserInteractive(isUserInteractiveAmount _: Bool) {}
    func setInputAccessoryView(visible: Bool) {
        accessoryVisible = visible
    }

    func setHistoryButton(isVisible: Bool) {
        historyVisible = isVisible
    }

    func switchEnableSendAllState(enabled: Bool) {
        sendAllEnabled = enabled
    }

    func switchEnableSendAllVisibility(isVisible: Bool) {
        sendAllVisible = isVisible
    }

    func applyLocalization() {}
}

final class SendPresenterModelFactory: SendViewModelFactoryProtocol {
    func buildRecipientViewModel(address: String, isValid: Bool, canEditing: Bool) -> RecipientViewModel {
        RecipientViewModel(address: address, icon: nil, isValid: isValid, canEditing: canEditing)
    }

    func buildNetworkViewModel(chain: ChainModel, canEdit: Bool) -> SelectNetworkViewModel {
        SelectNetworkViewModel(chainName: chain.name, iconViewModel: nil, canEdit: canEdit)
    }
}
