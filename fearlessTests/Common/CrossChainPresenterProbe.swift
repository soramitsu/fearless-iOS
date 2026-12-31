import BigInt
import SoraFoundation
import SSFModels
import SSFExtrinsicKit
import SSFXCM
import UIKit
@testable import fearless

final class CrossChainPresenterProbe: CrossChainInteractorInput {
    var deps: CrossChainDepsContainer.CrossChainConfirmationDeps?
    weak var output: CrossChainInteractorOutput?
    var setupHandler: ((CrossChainInteractorOutput) -> Void)?
    var origins: [ChainAsset?] = []
    var destinations: [ChainModel] = []
    struct Estimate {
        let origin: ChainAsset
        let destination: ChainModel
        let amount: Decimal?
    }

    var estimates: [Estimate] = []
    var recipients: [String] = []
    var addressResult: AddressValidationResult?
    func setup(with output: CrossChainInteractorOutput) { self.output = output; setupHandler?(output) }
    func didReceive(originChainAsset: ChainAsset?) { origins.append(originChainAsset) }
    func didReceive(destinationChain: ChainModel) { destinations.append(destinationChain) }
    func estimateFee(originChainAsset: ChainAsset, destinationChainModel: ChainModel, amount: Decimal?) {
        estimates
            .append(Estimate(origin: originChainAsset, destination: destinationChainModel, amount: amount))
    }

    func validate(address: String?, for _: ChainModel) -> AddressValidationResult {
        if let addressResult { return addressResult }
        guard let address, !address.isEmpty else { return .invalid(nil) }
        return .valid(address)
    }

    func fetchDestinationAccountInfo(address: String) { recipients.append(address) }
}

final class CrossChainPresenterViewProbe: UIViewController, CrossChainViewInput, Localizable {
    var asset: AssetBalanceViewModelProtocol?
    var amount: IAmountInputViewModel?
    var origin: SelectNetworkViewModel?
    var destination: SelectNetworkViewModel?
    var originFee: BalanceViewModelProtocol?
    var destinationFee: BalanceViewModelProtocol?
    var recipient: RecipientViewModel?
    var loading: [Bool] = []
    var amountUpdates = 0
    func didReceive(assetBalanceViewModel: AssetBalanceViewModelProtocol?) { asset = assetBalanceViewModel }
    func didReceive(amountInputViewModel: IAmountInputViewModel?) {
        amount = amountInputViewModel; amountUpdates += 1
    }

    func didReceive(originSelectNetworkViewModel: SelectNetworkViewModel) {
        origin = originSelectNetworkViewModel
    }

    func didReceive(destSelectNetworkViewModel: SelectNetworkViewModel?) {
        destination = destSelectNetworkViewModel
    }

    func didReceive(originFeeViewModel: LocalizableResource<BalanceViewModelProtocol>?) {
        originFee = originFeeViewModel?.value(for: Locale(identifier: "en_US"))
    }

    func didReceive(destinationFeeViewModel: LocalizableResource<BalanceViewModelProtocol>?) {
        destinationFee = destinationFeeViewModel?.value(for: Locale(identifier: "en_US"))
    }

    func didReceive(recipientViewModel: RecipientViewModel) { recipient = recipientViewModel }
    func setButtonLoadingState(isLoading: Bool) { loading.append(isLoading) }
    func applyLocalization() {}
}

final class CrossChainPickerProbe: UIViewController, SelectNetworkViewInput {
    func didReload() {}
    func bind(viewModel _: TextSearchViewModel?) {}
}

struct CrossChainModelProbe: CrossChainViewModelFactoryProtocol {
    func buildNetworkViewModel(chain: ChainModel) -> SelectNetworkViewModel {
        SelectNetworkViewModel(chainName: chain.name, iconViewModel: nil)
    }

    func buildRecipientViewModel(address: String, isValid: Bool) -> RecipientViewModel {
        RecipientViewModel(address: address, icon: nil, isValid: isValid, canEditing: true)
    }
}
