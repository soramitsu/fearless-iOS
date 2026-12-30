import SoraFoundation
import SSFModels
import UIKit
@testable import fearless

final class PoolPresenterRouter: StakingPoolMainRouterInput {
    struct Setup { let amount: Decimal?; let asset: ChainAsset; let wallet: MetaAccountModel }
    struct Management { let asset: ChainAsset; let wallet: MetaAccountModel; let status: NominationViewStatus? }
    var setups: [Setup] = []
    var management: [Management] = []
    var validators: [(ChainAsset, MetaAccountModel)] = []
    var selectors: [AssetSelectionStakingType] = []
    var accountSelections = 0
    var rewardDetails: [(Decimal, Decimal)] = []
    var accountActions: [String] = []
    let managementInput = PoolPresenterManagement()

    func showChainAssetSelection(
        from _: StakingPoolMainViewInput?, type: AssetSelectionStakingType, delegate _: AssetSelectionDelegate
    ) { selectors.append(type) }
    func showRewardDetails(
        from _: ControllerBackedProtocol?, maxReward: (title: String, amount: Decimal),
        avgReward: (title: String, amount: Decimal)
    ) { rewardDetails.append((maxReward.amount, avgReward.amount)) }
    func showSetupAmount(
        from _: ControllerBackedProtocol?, amount: Decimal?, chainAsset: ChainAsset, wallet: MetaAccountModel
    ) { setups.append(Setup(amount: amount, asset: chainAsset, wallet: wallet)) }
    func showAccountsSelection(from _: ControllerBackedProtocol?, moduleOutput _: WalletsManagmentModuleOutput) {
        accountSelections += 1
    }

    func showStakingManagement(
        chainAsset: ChainAsset, wallet: MetaAccountModel,
        status: NominationViewStatus?, from _: ControllerBackedProtocol?
    ) -> StakingPoolManagementModuleInput? {
        management.append(Management(asset: chainAsset, wallet: wallet, status: status)); return managementInput
    }

    func showPoolValidators(from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel) {
        validators.append((chainAsset, wallet))
    }

    func showCreateNewWallet(from _: ControllerBackedProtocol?) { accountActions.append("create") }
    func showImportWallet(defaultSource _: AccountImportSource, from _: ControllerBackedProtocol?) {
        accountActions.append("import")
    }

    func showBackupSelectWallet(from _: ControllerBackedProtocol?) { accountActions.append("backup") }
    func showGetPreinstalledWallet(from _: ControllerBackedProtocol?) { accountActions.append("preinstalled") }
}

final class PoolPresenterManagement: StakingPoolManagementModuleInput {
    var statuses: [NominationViewStatus] = []
    func didChange(status: NominationViewStatus) { statuses.append(status) }
}
