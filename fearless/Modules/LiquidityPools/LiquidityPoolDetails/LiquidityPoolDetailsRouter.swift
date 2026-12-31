import UIKit
import SSFModels
import SSFPools

final class LiquidityPoolDetailsRouter: LiquidityPoolDetailsRouterInput {
    private let isDisclaimerAccepted: () -> Bool
    private var afterDisclaimer: (() -> Void)?

    init(isDisclaimerAccepted: @escaping () -> Bool = { PolkaswapDisclaimerPolicy.isAccepted() }) {
        self.isDisclaimerAccepted = isDisclaimerAccepted
    }

    func showSupplyFlow(
        liquidityPair: LiquidityPair,
        chain: ChainModel,
        wallet: MetaAccountModel,
        availablePairs: [LiquidityPair]?,
        didSubmitTransactionClosure: @escaping (String) -> Void,
        from view: ControllerBackedProtocol?
    ) {
        guard let controller = LiquidityPoolSupplyAssembly.configureModule(
            chain: chain,
            wallet: wallet,
            liquidityPair: liquidityPair,
            availablePairs: availablePairs,
            didSubmitTransactionClosure: didSubmitTransactionClosure
        )?.view.controller else {
            return
        }

        open(controller, from: view)
    }

    func showRemoveFlow(
        liquidityPair: LiquidityPair,
        chain: ChainModel,
        wallet: MetaAccountModel,
        didSubmitTransactionClosure: @escaping (String) -> Void,
        from view: ControllerBackedProtocol?
    ) {
        guard let controller = LiquidityPoolRemoveLiquidityAssembly.configureModule(
            wallet: wallet,
            chain: chain,
            liquidityPair: liquidityPair,
            didSubmitTransactionClosure: didSubmitTransactionClosure
        )?.view.controller else {
            return
        }

        open(controller, from: view)
    }

    /// No liquidity action is submitted before the Polkaswap disclaimer is accepted. It is asked for here,
    /// because the confirmation at the end of the flow could only refuse.
    private func open(_ controller: UIViewController, from view: ControllerBackedProtocol?) {
        let push = { [weak view] in
            view?.controller.navigationController?.pushViewController(controller, animated: true)
            return ()
        }
        guard !isDisclaimerAccepted(),
              let disclaimer = PolkaswapDisclaimerAssembly.configureModule(moduleOutput: self) else {
            push()
            return
        }
        afterDisclaimer = push
        view?.controller.present(disclaimer.view.controller, animated: true)
    }
}

extension LiquidityPoolDetailsRouter: PolkaswapDisclaimerModuleOutput {
    func disclaimerDidRead() {
        afterDisclaimer?()
        afterDisclaimer = nil
    }
}
