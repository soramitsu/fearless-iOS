import SoraFoundation
import SSFModels
import UIKit
@testable import fearless

final class StakingMainPresenterRouter: StakingMainWireframeProtocolStub, @unchecked Sendable {
    struct Route {
        let kind: String
        let asset: ChainAsset
        let wallet: MetaAccountModel
    }

    var routes: [Route] = []
    var managedItems: [StakingManageOption] = []
    var managedContext: AnyObject?
    var assetSelections: [ChainAsset?] = []
    var accountSelections = 0
    var storySelections: [(Int, ChainAsset)] = []
    var rewardDetails: [(Decimal, Decimal)] = []
    var analyticsModes: [AnalyticsContainerViewMode] = []
    var amounts: [Decimal?] = []
    var alertCount = 0

    override func showSetupAmount(
        from _: StakingMainViewProtocol?, amount: Decimal?, chain: ChainModel,
        asset: AssetModel, selectedAccount: MetaAccountModel, rewardChainAsset _: ChainAsset?
    ) {
        amounts.append(amount)
        record("setup", ChainAsset(chain: chain, asset: asset), selectedAccount)
    }

    override func showManageStaking(
        from _: StakingMainViewProtocol?, items: [StakingManageOption],
        delegate _: ModalPickerViewControllerDelegate?, context: AnyObject?
    ) {
        managedItems = items
        managedContext = context
    }

    override func showChainAssetSelection(
        from _: StakingMainViewProtocol?, selectedChainAsset: ChainAsset?, delegate _: AssetSelectionDelegate
    ) { assetSelections.append(selectedChainAsset) }
    override func showAccountsSelection(
        from _: StakingMainViewProtocol?, moduleOutput _: WalletsManagmentModuleOutput
    ) {
        accountSelections += 1
    }

    override func showStories(from _: ControllerBackedProtocol?, startingFrom index: Int, chainAsset: ChainAsset) {
        storySelections.append((index, chainAsset))
    }

    override func showRewardDetails(
        from _: ControllerBackedProtocol?, maxReward: (title: String, amount: Decimal),
        avgReward: (title: String, amount: Decimal)
    ) { rewardDetails.append((maxReward.amount, avgReward.amount)) }
    override func showBondMore(
        from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel, flow _: StakingBondMoreFlow
    ) { record("bondMore", chainAsset, wallet) }
    override func showNominatorValidators(
        from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel
    ) { record("validators", chainAsset, wallet) }
    override func showRedeem(
        from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel,
        flow _: StakingRedeemConfirmationFlow
    ) { record("redeem", chainAsset, wallet) }
    override func showAnalytics(
        from _: ControllerBackedProtocol?, mode: AnalyticsContainerViewMode, chainAsset: ChainAsset,
        wallet: MetaAccountModel, flow _: AnalyticsRewardsFlow
    ) {
        analyticsModes.append(mode)
        record("analytics", chainAsset, wallet)
    }

    override func showStakingBalance(
        from _: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: MetaAccountModel, flow _: StakingBalanceFlow
    ) { record("balance", chainAsset, wallet) }
    override func showRewardDestination(
        from _: ControllerBackedProtocol?, chain: ChainModel, asset: AssetModel,
        selectedAccount: MetaAccountModel, rewardChainAsset _: ChainAsset?
    ) { record("rewardDestination", ChainAsset(chain: chain, asset: asset), selectedAccount) }
    override func showControllerAccount(
        from _: ControllerBackedProtocol?, chain: ChainModel, asset: AssetModel, selectedAccount: MetaAccountModel
    ) { record("controller", ChainAsset(chain: chain, asset: asset), selectedAccount) }
    override func showRewardPayoutsForNominator(
        from _: ControllerBackedProtocol?, stashAddress _: AccountAddress,
        chainAsset: ChainAsset, wallet: MetaAccountModel
    ) { record("nominatorPayout", chainAsset, wallet) }
    override func showRewardPayoutsForValidator(
        from _: ControllerBackedProtocol?, stashAddress _: AccountAddress,
        chainAsset: ChainAsset, wallet: MetaAccountModel
    ) { record("validatorPayout", chainAsset, wallet) }
    override func showYourValidatorInfo(
        chainAsset: ChainAsset, selectedAccount: MetaAccountModel, flow _: ValidatorInfoFlow,
        from _: ControllerBackedProtocol?
    ) { record("validatorInfo", chainAsset, selectedAccount) }
    override func present(viewModel _: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alertCount += 1
    }

    override func proceedToSelectValidatorsStart(
        from _: StakingMainViewProtocol?, existingBonding _: ExistingBonding,
        chain: ChainModel, asset: AssetModel, selectedAccount: MetaAccountModel
    ) { record("setupValidators", ChainAsset(chain: chain, asset: asset), selectedAccount) }

    private func record(_ kind: String, _ asset: ChainAsset, _ wallet: MetaAccountModel) {
        routes.append(Route(kind: kind, asset: asset, wallet: wallet))
    }
}
