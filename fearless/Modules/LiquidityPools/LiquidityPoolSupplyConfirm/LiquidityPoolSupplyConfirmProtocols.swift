import BigInt
import SSFPools
import SSFModels

typealias LiquidityPoolSupplyConfirmModuleCreationResult = (
    view: LiquidityPoolSupplyConfirmViewInput,
    input: LiquidityPoolSupplyConfirmModuleInput
)

protocol LiquidityPoolSupplyConfirmRouterInput: AnyObject, BaseErrorPresentable, SheetAlertPresentable, AnyDismissable, AllDonePresentable {
    func complete(
        on view: ControllerBackedProtocol?,
        title: String,
        chainAsset: ChainAsset
    )
}

protocol LiquidityPoolSupplyConfirmModuleInput: AnyObject {}

protocol LiquidityPoolSupplyConfirmModuleOutput: AnyObject {}

struct SupplyLiquidityConfirmLoadingCollector {
    var feeReady: Bool

    init() {
        feeReady = false
    }

    var isReady: Bool {
        feeReady
    }
}

protocol LiquidityPoolSupplyConfirmViewInput: ControllerBackedProtocol {
    func didReceiveNetworkFee(fee: BalanceViewModelProtocol?)
    func setButtonLoadingState(isLoading: Bool)
    func didReceiveViewModel(_ viewModel: LiquidityPoolSupplyViewModel)
    func didReceiveConfirmationViewModel(_ viewModel: LiquidityPoolSupplyConfirmViewModel?)
}

protocol LiquidityPoolSupplyConfirmInteractorInput: AnyObject {
    func setup(with output: LiquidityPoolSupplyConfirmInteractorOutput)
    func estimateFee(supplyLiquidityInfo: SupplyLiquidityInfo)
    func submit(supplyLiquidityInfo: SupplyLiquidityInfo)
}
