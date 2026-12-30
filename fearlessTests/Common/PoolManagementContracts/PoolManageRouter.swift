import SoraFoundation
import SSFModels
@testable import fearless

final class PoolManageRouter: StakingPoolManagementRouterInput {
    struct Route {
        let kind: String
        let asset: ChainAsset
        let wallet: MetaAccountModel
        weak var view: ControllerBackedProtocol?
    }

    struct Selection {
        let poolId: UInt32
        let state: InitiatedBonding
    }

    var routes: [Route] = []
    var selections: [Selection] = []
    var claimAmounts: [Decimal] = []
    var pools: [StakingPool] = []
    var poolStatuses: [NominationViewStatus?] = []
    var options: [TitleWithSubtitleViewModel] = []
    var optionCallback: ModalPickerSelectionCallback?
    var dismissals = 0
    weak var dismissedView: ControllerBackedProtocol?
    let infoModule = PoolManageInfoModule()

    func dismiss(view: ControllerBackedProtocol?) { dismissals += 1
        dismissedView = view
    }

    func presentStakeMoreFlow(
        flow: StakingBondMoreFlow,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        from view: ControllerBackedProtocol?
    ) {
        if case .pool = flow { routes.append(Route(kind: "stake", asset: chainAsset, wallet: wallet, view: view)) }
    }

    func presentUnbondFlow(
        flow: StakingUnbondSetupFlow,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        from view: ControllerBackedProtocol?
    ) {
        if case .pool = flow {
            routes.append(Route(kind: "unstake", asset: chainAsset, wallet: wallet, view: view))
        }
    }

    func presentPoolInfo(
        stakingPool: StakingPool,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        status: NominationViewStatus?,
        from view: ControllerBackedProtocol?
    )
        -> StakingPoolInfoModuleInput? {
        pools.append(stakingPool)
        poolStatuses.append(status)
        routes.append(Route(kind: "info", asset: chainAsset, wallet: wallet, view: view))
        return infoModule
    }

    func presentOptions(
        viewModels: [TitleWithSubtitleViewModel],
        callback: ModalPickerSelectionCallback?,
        from _: ControllerBackedProtocol?
    ) {
        options = viewModels
        optionCallback = callback
    }

    func presentClaim(
        rewardAmount: Decimal,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        from view: ControllerBackedProtocol?
    ) {
        claimAmounts.append(rewardAmount)
        routes.append(Route(kind: "claim", asset: chainAsset, wallet: wallet, view: view))
    }

    func presentRedeemFlow(
        flow: StakingRedeemConfirmationFlow,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        from view: ControllerBackedProtocol?
    ) {
        if case .pool = flow { routes.append(Route(kind: "redeem", asset: chainAsset, wallet: wallet, view: view))
        }
    }

    func proceedToSelectValidatorsStart(
        from view: ControllerBackedProtocol?,
        poolId: UInt32,
        state: InitiatedBonding,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel
    ) {
        selections.append(Selection(poolId: poolId, state: state))
        routes.append(Route(kind: "validators", asset: chainAsset, wallet: wallet, view: view))
    }
}

final class PoolManageInfoModule: StakingPoolInfoModuleInput {
    var statuses: [NominationViewStatus] = []
    func didChange(status: NominationViewStatus) { statuses.append(status) }
}
