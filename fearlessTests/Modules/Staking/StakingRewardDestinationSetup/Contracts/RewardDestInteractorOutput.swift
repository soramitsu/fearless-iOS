import Foundation
@testable import fearless

final class RewardDestInteractorOutput: StakingRewardDestSetupInteractorOutputProtocol {
    var fees: [Result<RuntimeDispatchInfo, Error>] = []
    var stashes: [Result<fearless.ChainAccountResponse?, Error>] = []
    var controllers: [Result<fearless.ChainAccountResponse?, Error>] = []
    var stashItems: [Result<StashItem?, Error>] = []
    var ledgers: [Result<StakingLedger?, Error>] = []
    var destinations: [Result<RewardDestination<fearless.ChainAccountResponse>?, Error>] = []
    var addresses: [Result<RewardDestination<String>?, Error>] = []
    var calculators: [Result<RewardCalculatorEngineProtocol?, Error>] = []
    var accounts: [Result<[fearless.ChainAccountResponse], Error>] = []
    var nominations: [Result<Nomination?, Error>] = []
    var balances: [Result<AccountInfo?, Error>] = []
    var calculatorThreads: [Bool] = []
    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) { fees.append(result) }
    func didReceiveStashItem(result: Result<StashItem?, Error>) { stashItems.append(result) }
    func didReceiveController(result: Result<fearless.ChainAccountResponse?, Error>) { controllers.append(result) }
    func didReceiveStash(result: Result<fearless.ChainAccountResponse?, Error>) { stashes.append(result) }
    func didReceiveStakingLedger(result: Result<StakingLedger?, Error>) { ledgers.append(result) }
    func didReceiveRewardDestinationAccount(result: Result<
        RewardDestination<fearless.ChainAccountResponse>?,
        Error
    >) {
        destinations.append(result)
    }

    func didReceiveRewardDestinationAddress(result: Result<RewardDestination<String>?, Error>) {
        addresses.append(result)
    }

    func didReceiveCalculator(result: Result<RewardCalculatorEngineProtocol?, Error>) {
        calculators.append(result); calculatorThreads.append(Thread.isMainThread)
    }

    func didReceiveAccounts(result: Result<[fearless.ChainAccountResponse], Error>) { accounts.append(result) }
    func didReceiveNomination(result: Result<Nomination?, Error>) { nominations.append(result) }
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>) { balances.append(result) }
}
