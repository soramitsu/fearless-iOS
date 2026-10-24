import Foundation
import SSFModels

final class StakingBalanceWireframe: StakingBalanceWireframeProtocol {
    func showBondMore(
        from view: ControllerBackedProtocol?,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        flow: StakingBondMoreFlow
    ) {
        guard let bondMoreView = StakingBondMoreViewFactory.createView(
            chainAsset: chainAsset,
            wallet: wallet,
            flow: flow
        ) else { return }
        let navigationController = ImportantFlowViewFactory.createNavigation(from: bondMoreView.controller)
        StakingModalFlows.present(navigationController, from: view?.controller)
    }

    func showUnbond(
        from view: ControllerBackedProtocol?,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        flow: StakingUnbondSetupFlow
    ) {
        guard let unbondView = StakingUnbondSetupViewFactory.createView(
            chainAsset: chainAsset,
            wallet: wallet,
            flow: flow
        ) else {
            return
        }

        let navigationController = ImportantFlowViewFactory.createNavigation(from: unbondView.controller)

        StakingModalFlows.present(navigationController, from: view?.controller)
    }

    func showRedeem(
        from view: ControllerBackedProtocol?,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        flow: StakingRedeemConfirmationFlow
    ) {
        var redeemCompletion: (() -> Void)?
        if case .parachain = flow {
            redeemCompletion = {
                view?.controller.navigationController?.popViewController(animated: true)
            }
        }
        guard let redeemView = StakingRedeemConfirmationViewFactory.createView(
            chainAsset: chainAsset,
            wallet: wallet,
            flow: flow,
            redeemCompletion: redeemCompletion
        ) else {
            return
        }

        let navigationController = ImportantFlowViewFactory.createNavigation(from: redeemView.controller)

        StakingModalFlows.present(navigationController, from: view?.controller)
    }

    func showRebondSetup(from view: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel) {
        let rebondView: ControllerBackedProtocol? = StakingRebondSetupViewFactory.createView(
            chain: chainAsset.chain,
            asset: chainAsset.asset,
            selectedAccount: wallet
        )

        guard let controller = rebondView?.controller else {
            return
        }

        let navigationController = ImportantFlowViewFactory.createNavigation(from: controller)

        StakingModalFlows.present(navigationController, from: view?.controller)
    }

    func showRebondConfirm(
        from view: ControllerBackedProtocol?,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        flow: StakingRebondConfirmationFlow
    ) {
        let rebondView: ControllerBackedProtocol? = StakingRebondConfirmationViewFactory.createView(
            chainAsset: chainAsset,
            wallet: wallet,
            flow: flow
        )

        guard let controller = rebondView?.controller else {
            return
        }

        let navigationController = ImportantFlowViewFactory.createNavigation(from: controller)

        StakingModalFlows.present(navigationController, from: view?.controller)
    }

    func cancel(from view: ControllerBackedProtocol?) {
        view?.controller.navigationController?.popViewController(animated: true)
    }
}
