import BigInt
import SSFModels
@testable import fearless

final class PoolMainOutput: StakingPoolMainInteractorOutput {
    var balances: [AccountInfo?] = []
    var assets: [ChainAsset] = []
    var engines: [RewardCalculatorEngineProtocol?] = []
    var wallets: [MetaAccountModel] = []
    var networks: [StakingPoolNetworkInfo] = []
    var members: [StakingPoolMember?] = []
    var eras: [EraIndex?] = []
    var stakers: [EraStakersInfo] = []
    var countdowns: [Result<EraCountdown, Error>] = []
    var rewards: [StakingPoolRewards?] = []
    var pools: [StakingPool?] = []
    var pallets: [Result<Data, Error>] = []
    var poolBalances: [AccountInfo?] = []
    var minimums: [Result<BigUInt, Error>] = []
    var nominations: [Nomination?] = []
    var errors: [StakingPoolMainError] = []
    var pending: [BigUInt?] = []
    var pendingErrors: [Error] = []
    var rewardThreads: [Bool] = []
    func didReceive(accountInfo: AccountInfo?) { balances.append(accountInfo) }
    func didReceive(chainAsset: ChainAsset) { assets.append(chainAsset) }
    func didReceive(rewardCalculatorEngine: RewardCalculatorEngineProtocol?) {
        engines.append(rewardCalculatorEngine); rewardThreads.append(Thread.isMainThread)
    }

    func didReceive(wallet: MetaAccountModel) { wallets.append(wallet) }
    func didReceive(networkInfo: StakingPoolNetworkInfo) { networks.append(networkInfo) }
    func didReceive(stakeInfo: StakingPoolMember?) { members.append(stakeInfo) }
    func didReceive(era: EraIndex?) { eras.append(era) }
    func didReceive(eraStakersInfo: EraStakersInfo) { stakers.append(eraStakersInfo) }
    func didReceive(eraCountdownResult: Result<EraCountdown, Error>) { countdowns.append(eraCountdownResult) }
    func didReceive(poolRewards: StakingPoolRewards?) { rewards.append(poolRewards) }
    func didReceive(stakingPool: StakingPool?) { pools.append(stakingPool) }
    func didReceive(palletIdResult: Result<Data, Error>) { pallets.append(palletIdResult) }
    func didReceive(poolAccountInfo: AccountInfo?) { poolBalances.append(poolAccountInfo) }
    func didReceive(existentialDepositResult: Result<BigUInt, Error>) {
        minimums.append(existentialDepositResult)
    }

    func didReceive(nomination: Nomination?) { nominations.append(nomination) }
    func didReceiveError(_ error: StakingPoolMainError) { errors.append(error) }
    func didReceive(pendingRewards: BigUInt?) { pending.append(pendingRewards) }
    func didReceive(pendingRewardsError: Error) { pendingErrors.append(pendingRewardsError) }
}
