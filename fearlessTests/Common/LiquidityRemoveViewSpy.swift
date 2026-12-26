import SoraFoundation
import UIKit
@testable import fearless

final class LiquidityRemoveViewSpy: UIViewController, LiquidityPoolRemoveLiquidityViewInput, Localizable {
    func applyLocalization() {}

    var xorBalances: [BalanceViewModelProtocol?] = []
    var fromBalances: [AssetBalanceViewModelProtocol?] = []
    var toBalances: [AssetBalanceViewModelProtocol?] = []
    var fromInputs: [IAmountInputViewModel?] = []
    var toInputs: [IAmountInputViewModel?] = []
    var fees: [BalanceViewModelProtocol?] = []
    var loading: [Bool] = []
    var quoteUpdates = 0
    func didReceiveXorBalanceViewModel(balanceViewModel: BalanceViewModelProtocol?) {
        xorBalances.append(balanceViewModel)
    }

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
    func setButtonLoadingState(isLoading: Bool) { loading.append(isLoading) }
}
