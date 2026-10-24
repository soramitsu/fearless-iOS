import Foundation
import UIKit
import SSFModels

final class StakingPoolMainRouter: StakingPoolMainRouterInput {
    func showSetupAmount(
        from view: ControllerBackedProtocol?,
        amount: Decimal?,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel
    ) {
        guard let poolStartModule = StakingPoolStartAssembly.configureModule(
            wallet: wallet,
            chainAsset: chainAsset,
            amount: amount
        ) else {
            return
        }

        let navigationController = ImportantFlowViewFactory.createNavigation(from: poolStartModule.view.controller)

        StakingModalFlows.present(navigationController, from: view?.controller)
    }

    func showChainAssetSelection(
        from view: StakingPoolMainViewInput?,
        type: AssetSelectionStakingType,
        delegate: AssetSelectionDelegate
    ) {
        let stakingFilter: AssetSelectionFilter = { asset in asset.staking != nil }

        guard let selectedMetaAccount = SelectedWalletSettings.shared.value,
              let selectionView = AssetSelectionViewFactory.createView(
                  delegate: delegate,
                  type: type,
                  selectedMetaAccount: selectedMetaAccount,
                  assetFilter: stakingFilter,
                  assetSelectionType: .staking
              ) else {
            return
        }

        let navigationController = FearlessNavigationController(
            rootViewController: selectionView.controller
        )

        StakingModalFlows.present(navigationController, from: view?.controller)
    }

    func showRewardDetails(
        from view: ControllerBackedProtocol?,
        maxReward: (title: String, amount: Decimal),
        avgReward: (title: String, amount: Decimal)
    ) {
        let infoVew = ModalInfoFactory.createRewardDetails(for: maxReward, avgReward: avgReward)

        StakingModalFlows.present(infoVew, from: view?.controller)
    }

    func showAccountsSelection(
        from view: ControllerBackedProtocol?,
        moduleOutput: WalletsManagmentModuleOutput
    ) {
        guard
            let module = WalletsManagmentAssembly.configureModule(
                shouldSaveSelected: true,
                moduleOutput: moduleOutput
            )
        else {
            return
        }

        StakingModalFlows.present(module.view.controller, from: view?.controller)
    }

    func showStakingManagement(
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        status: NominationViewStatus?,
        from view: ControllerBackedProtocol?
    ) -> StakingPoolManagementModuleInput? {
        guard let module = StakingPoolManagementAssembly.configureModule(
            chainAsset: chainAsset,
            wallet: wallet,
            status: status
        ) else {
            return nil
        }

        let navigationController = ImportantFlowViewFactory.createNavigation(from: module.view.controller)

        StakingModalFlows.present(navigationController, from: view?.controller)

        return module.input
    }

    func showPoolValidators(
        from view: ControllerBackedProtocol?,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel
    ) {
        guard let validatorsView = YourValidatorListViewFactory.createView(
            chainAsset: chainAsset,
            wallet: wallet,
            flow: .pool
        ) else {
            return
        }

        let navigationController = ImportantFlowViewFactory.createNavigation(
            from: validatorsView.controller
        )

        StakingModalFlows.present(navigationController, from: view?.controller)
    }
}
