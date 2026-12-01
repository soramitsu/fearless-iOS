import BigInt
import Foundation
import SSFUtils
@testable import fearless

final class UnbondStateOutput: StakingUnbondSetupModelStateListener {
    var events: [String] = []
    var errors: [Error] = []
    func didReceiveError(error: Error) { errors.append(error) }
    func provideInputViewModel() { events.append("input") }
    func provideFeeViewModel() { events.append("fee") }
    func provideAssetViewModel() { events.append("asset") }
    func provideBondingDuration() { events.append("duration") }
    func provideAccountViewModel() { events.append("account") }
    func provideCollatorViewModel() { events.append("collator") }
    func updateFeeIfNeeded() { events.append("estimate") }
}

final class UnbondCallProbe: SubstrateCallFactoryDefault {
    var amounts: [BigUInt] = []
    var accounts: [Data] = []
    var payees: [RewardDestinationArg] = []
    init() { super.init(runtimeService: DummyRuntimeProvider()) }
    func clear() { amounts = []; accounts = []; payees = [] }
    override func chill() -> any RuntimeCallable {
        RuntimeCall(moduleName: "recorded", callName: "chill")
    }

    override func unbond(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount)
        return RuntimeCall(moduleName: "recorded", callName: "unbond")
    }

    override func setPayee(for destination: RewardDestinationArg) -> any RuntimeCallable {
        payees.append(destination)
        return RuntimeCall(moduleName: "recorded", callName: "setPayee")
    }

    override func poolUnbond(accountId: Data, amount: BigUInt) -> any RuntimeCallable {
        accounts.append(accountId); amounts.append(amount)
        return RuntimeCall(moduleName: "recorded", callName: "poolUnbond")
    }

    override func scheduleRevokeDelegation(candidate: Data) -> any RuntimeCallable {
        accounts.append(candidate)
        return RuntimeCall(moduleName: "recorded", callName: "revoke")
    }

    override func scheduleDelegatorBondLess(candidate: Data, amount: BigUInt) -> any RuntimeCallable {
        accounts.append(candidate); amounts.append(amount)
        return RuntimeCall(moduleName: "recorded", callName: "delegatorLess")
    }

    override func scheduleCandidateBondLess(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount)
        return RuntimeCall(moduleName: "recorded", callName: "candidateLess")
    }
}

struct UnbondStateHandle {
    let state: StakingUnbondSetupViewModelState
    let fee: (Result<RuntimeDispatchInfo, Error>) -> Void
    let account: (Result<AccountInfo?, Error>) -> Void
}
