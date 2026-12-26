import SoraFoundation
import UIKit
@testable import fearless

final class LiquiditySupplyViewSpy: UIViewController, LiquidityPoolSupplyViewInput, Localizable {
    func applyLocalization() {}
    var fromBalances: [AssetBalanceViewModelProtocol?] = []
    var toBalances: [AssetBalanceViewModelProtocol?] = []
    var fromInputs: [IAmountInputViewModel?] = []
    var toInputs: [IAmountInputViewModel?] = []
    var fees: [BalanceViewModelProtocol?] = []
    var models: [LiquidityPoolSupplyViewModel] = []
    var loading: [Bool] = []
    var quoteUpdates = 0
    func didReceiveSwapFrom(viewModel: AssetBalanceViewModelProtocol?) { fromBalances.append(viewModel) }
    func didReceiveSwapTo(viewModel: AssetBalanceViewModelProtocol?) { toBalances.append(viewModel) }
    func didReceiveSwapFrom(amountInputViewModel: IAmountInputViewModel?) {
        fromInputs.append(amountInputViewModel)
    }

    func didReceiveSwapTo(amountInputViewModel: IAmountInputViewModel?) {
        toInputs.append(amountInputViewModel)
    }

    func didReceiveSwapQuoteReady() { quoteUpdates += 1 }
    func didReceiveNetworkFee(fee: BalanceViewModelProtocol?) { fees.append(fee) }
    func didReceiveViewModel(_ viewModel: LiquidityPoolSupplyViewModel) { models.append(viewModel) }
    func setButtonLoadingState(isLoading: Bool) { loading.append(isLoading) }
}
