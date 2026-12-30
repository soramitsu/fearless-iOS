import BigInt
import Foundation
@testable import fearless

final class PoolManageIOOutput: StakingPoolManagementInteractorOutput {
    var members: [StakingPoolMember?] = []
    var memberErrors: [NSError] = []
    var eras: [EraStakersInfo] = []
    var eraErrors: [NSError] = []
    var countdowns: [Result<EraCountdown, Error>] = []
    var pools: [StakingPool?] = []
    var balances: [Result<AccountInfo?, Error>] = []
    var errors: [NSError] = []
    var durations: [StakingDuration] = []
    var rewards: [StakingPoolRewards?] = []
    var rewardErrors: [NSError] = []
    var poolBalances: [AccountInfo?] = []
    var deposits: [Result<BigUInt, Error>] = []
    var pallets: [Result<Data, Error>] = []
    var validators: [Result<[ElectedValidatorInfo], Error>] = []
    var nominations: [Nomination?] = []
    var pending: [BigUInt?] = []
    var pendingErrors: [NSError] = []
    var mainDeliveries: [Bool] = []

    func didReceive(stakeInfo: StakingPoolMember?) {
        members.append(stakeInfo)
        mainDeliveries.append(Thread.isMainThread)
    }

    func didReceive(stakeInfoError: Error) { memberErrors.append(stakeInfoError as NSError) }
    func didReceive(eraStakersInfo: EraStakersInfo) { eras.append(eraStakersInfo) }
    func didReceive(eraCountdownResult: Result<EraCountdown, Error>) { countdowns.append(eraCountdownResult) }
    func didReceive(eraStakersInfoError: Error) { eraErrors.append(eraStakersInfoError as NSError) }
    func didReceive(stakingPool: StakingPool?) {
        pools.append(stakingPool)
        mainDeliveries.append(Thread.isMainThread)
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>) { balances.append(result) }
    func didReceive(error: Error) { errors.append(error as NSError) }
    func didReceive(stakingDuration: StakingDuration) { durations.append(stakingDuration) }
    func didReceive(poolRewards: StakingPoolRewards?) { rewards.append(poolRewards) }
    func didReceive(poolRewardsError: Error) { rewardErrors.append(poolRewardsError as NSError) }
    func didReceive(poolAccountInfo: AccountInfo?) { poolBalances.append(poolAccountInfo) }
    func didReceive(existentialDepositResult: Result<BigUInt, Error>) { deposits.append(existentialDepositResult) }
    func didReceive(palletIdResult: Result<Data, Error>) { pallets.append(palletIdResult) }
    func didReceiveValidators(result: Result<[ElectedValidatorInfo], Error>) { validators.append(result) }
    func didReceive(nomination: Nomination?) { nominations.append(nomination) }
    func didReceive(pendingRewards: BigUInt?) { pending.append(pendingRewards) }
    func didReceive(pendingRewardsError: Error) { pendingErrors.append(pendingRewardsError as NSError) }
}
