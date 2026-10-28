import Foundation
import SoraFoundation
import BigInt
import SSFModels

// MARK: - StakingPoolMainInteractorOutput

extension StakingPoolMainPresenter: StakingPoolMainInteractorOutput {
    func didReceive(poolAccountInfo: AccountInfo?) {
        self.poolAccountInfo = poolAccountInfo
        provideStakeInfoViewModel()
    }

    func didReceive(palletIdResult: Result<Data, Error>) {
        switch palletIdResult {
        case let .success(palletId):
            self.palletId = palletId
            fetchPoolBalance()
            fetchPoolNomination()
        case .failure:
            break
        }
    }

    func didReceive(stakingPool: StakingPool?) {
        poolInfo = stakingPool
        fetchPoolBalance()
        fetchPoolNomination()
        provideStakeInfoViewModel()
    }

    func didReceive(era: EraIndex?) {
        self.era = era

        provideStakeInfoViewModel()
    }

    func didReceive(eraStakersInfo: EraStakersInfo) {
        self.eraStakersInfo = eraStakersInfo

        provideStakeInfoViewModel()
    }

    func didReceive(eraCountdownResult: Result<EraCountdown, Error>) {
        switch eraCountdownResult {
        case let .success(eraCountdown):
            self.eraCountdown = eraCountdown
        case let .failure(error):
            logger?.error("StakingPoolMainPresenter:eraCountdownResult:error: \(error.localizedDescription)")
        }
    }

    func didReceive(accountInfo: AccountInfo?) {
        self.accountInfo = accountInfo

        provideBalanceViewModel()
        provideRewardEstimationViewModel()
        provideStakeInfoViewModel()
    }

    func didReceive(chainAsset: ChainAsset) {
        if self.chainAsset.chainAssetId != chainAsset.chainAssetId {
            if case .absolute? = inputResult { inputResult = nil }
            resetContext()
        }
        balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: chainAsset.assetDisplayInfo,
            selectedMetaAccount: wallet
        )

        self.chainAsset = chainAsset

        provideBalanceViewModel()
        provideRewardEstimationViewModel()

        view?.didReceiveChainAsset(chainAsset)
    }

    func didReceive(rewardCalculatorEngine: RewardCalculatorEngineProtocol?) {
        self.rewardCalculatorEngine = rewardCalculatorEngine

        provideRewardEstimationViewModel()
    }

    func didReceive(wallet: MetaAccountModel) {
        if self.wallet.metaId != wallet.metaId { resetContext() }
        self.wallet = wallet

        balanceViewModelFactory = BalanceViewModelFactory(
            targetAssetInfo: chainAsset.assetDisplayInfo,
            selectedMetaAccount: wallet
        )

        provideBalanceViewModel()
        provideRewardEstimationViewModel()
    }

    func didReceive(networkInfo: StakingPoolNetworkInfo) {
        let viewModels = viewModelFactory.buildNetworkInfoViewModels(networkInfo: networkInfo, chainAsset: chainAsset)
        view?.didReceiveNetworkInfoViewModels(viewModels)
    }

    func didReceive(stakeInfo: StakingPoolMember?) {
        self.stakeInfo = stakeInfo
        provideStakeInfoViewModel()

        fetchPoolNomination()
    }

    func didReceive(poolRewards: StakingPoolRewards?) {
        self.poolRewards = poolRewards
        provideStakeInfoViewModel()
    }

    func didReceive(existentialDepositResult: Result<BigUInt, Error>) {
        switch existentialDepositResult {
        case let .success(existentialDeposit):
            self.existentialDeposit = existentialDeposit
            provideStakeInfoViewModel()
        case let .failure(error):
            logger?.error("StakingPoolMainPresenter:existentialDepositResult:error: \(error.localizedDescription)")
        }
    }

    func didReceive(nomination: Nomination?) {
        self.nomination = nomination
        provideStakeInfoViewModel()
    }

    func didReceiveError(_ error: StakingPoolMainError) {
        logger?.error("\(error)")
    }

    func didReceive(pendingRewards: BigUInt?) {
        self.pendingRewards = pendingRewards
        provideStakeInfoViewModel()
    }

    func didReceive(pendingRewardsError: Error) {
        logger?.error("\(pendingRewardsError)")
    }
}
