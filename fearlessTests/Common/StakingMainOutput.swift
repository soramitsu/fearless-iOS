import BigInt
import SSFModels
@testable import fearless

final class StakingMainOutput: StakingMainInteractorOutputProtocol {
    var wallets: [MetaAccountModel] = []
    var addresses: [String] = []
    var balances: [AccountInfo?] = []
    var calculators: [RewardCalculatorEngineProtocol] = []
    var eras: [EraStakersInfo] = []
    var networks: [NetworkStakingInfo] = []
    var chains: [ChainAsset] = []
    var rewardAssets: [ChainAsset?] = []
    var countdowns: [Result<EraCountdown, Error>] = []
    var stashes: [StashItem?] = []
    var ledgers: [StakingLedger?] = []
    var nominations: [Nomination?] = []
    var validators: [ValidatorPrefs?] = []
    var payees: [RewardDestinationArg?] = []
    var rewards: [TotalRewardItem] = []
    var errors: [(String, Error)] = []
    var analytics: [Result<[SubqueryRewardItemData]?, Error>] = []
    var minimums: [Result<BigUInt?, Error>] = []
    var counts: [Result<UInt32?, Error>] = []
    var maximums: [Result<UInt32?, Error>] = []
    var limits: [UInt32?] = []
    var controllers: [Result<ChainAccountResponse?, Error>] = []
    var expansions: [Bool] = []
    var delegations: [[ParachainStakingDelegationInfo]?] = []
    var rounds: [ParachainStakingRoundInfo?] = []
    var blocks: [UInt32?] = []
    func didReceive(selectedWallet: MetaAccountModel) { wallets.append(selectedWallet) }
    func didReceive(selectedAddress: String) { addresses.append(selectedAddress) }
    func didReceive(totalReward: TotalRewardItem) { rewards.append(totalReward) }
    func didReceive(totalReward: Error) { errors.append(("reward", totalReward)) }
    func didReceive(accountInfo: AccountInfo?) { balances.append(accountInfo) }
    func didReceive(balanceError: Error) { errors.append(("balance", balanceError)) }
    func didReceive(calculator: RewardCalculatorEngineProtocol) { calculators.append(calculator) }
    func didReceive(calculatorError: Error) { errors.append(("calculator", calculatorError)) }
    func didReceive(stashItem: StashItem?) { stashes.append(stashItem) }
    func didReceive(stashItemError: Error) { errors.append(("stashItem", stashItemError)) }
    func didReceive(ledgerInfo: StakingLedger?) { ledgers.append(ledgerInfo) }
    func didReceive(ledgerInfoError: Error) { errors.append(("ledgerInfo", ledgerInfoError)) }
    func didReceive(nomination: Nomination?) { nominations.append(nomination) }
    func didReceive(nominationError: Error) { errors.append(("nomination", nominationError)) }
    func didReceive(validatorPrefs: ValidatorPrefs?) { validators.append(validatorPrefs) }
    func didReceive(validatorError: Error) { errors.append(("validator", validatorError)) }
    func didReceive(eraStakersInfo: EraStakersInfo) { eras.append(eraStakersInfo) }
    func didReceive(eraStakersInfoError: Error) { errors.append(("eraStakersInfo", eraStakersInfoError)) }
    func didReceive(networkStakingInfo: NetworkStakingInfo) { networks.append(networkStakingInfo) }
    func didReceive(networkStakingInfoError: Error) { errors.append(("networkStakingInfo", networkStakingInfoError)) }
    func didReceive(payee: RewardDestinationArg?) { payees.append(payee) }
    func didReceive(payeeError: Error) { errors.append(("payee", payeeError)) }
    func didReceive(newChainAsset: ChainAsset) { chains.append(newChainAsset) }
    func didReceieve(subqueryRewards: Result<[SubqueryRewardItemData]?, Error>, period _: AnalyticsPeriod) {
        analytics.append(subqueryRewards)
    }

    func didReceiveMinNominatorBond(result: Result<BigUInt?, Error>) { minimums.append(result) }
    func didReceiveCounterForNominators(result: Result<UInt32?, Error>) { counts.append(result) }
    func didReceiveMaxNominatorsCount(result: Result<UInt32?, Error>) { maximums.append(result) }
    func didReceive(eraCountdownResult: Result<EraCountdown, Error>) { countdowns.append(eraCountdownResult) }
    func didReceive(rewardChainAsset: ChainAsset?) { rewardAssets.append(rewardChainAsset) }
    func didReceiveMaxNominatorsPerValidator(_ maxNominatorsPerValidator: UInt32?) {
        limits.append(maxNominatorsPerValidator)
    }

    func didReceiveControllerAccount(result: Result<ChainAccountResponse?, Error>) { controllers.append(result) }
    func networkInfoViewExpansion(isExpanded: Bool) { expansions.append(isExpanded) }
    func didReceive(delegationInfos: [ParachainStakingDelegationInfo]?) { delegations.append(delegationInfos) }
    func didReceiveRound(round: ParachainStakingRoundInfo?) { rounds.append(round) }
    func didReceiveCurrentBlock(currentBlock: UInt32?) { blocks.append(currentBlock) }
    func didReceiveScheduledRequests(requests _: [AccountAddress: [ParachainStakingScheduledRequest]]?) {}
    func didReceiveTopDelegations(delegations _: [AccountAddress: ParachainStakingDelegations]?) {}
    func didReceiveBottomDelegations(delegations _: [AccountAddress: ParachainStakingDelegations]?) {}
}
