import BigInt
import Foundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class UnbondConfirmationFixture {
    enum Mode: CaseIterable { case relay, pool, parachain }
    let data = UnbondStateFixture()
    let output = UnbondConfirmationOutput()
    let calls = UnbondConfirmationCalls()

    func relay(amount: Decimal = 12) throws -> StakingUnbondConfirmRelaychainViewModelState {
        let state = StakingUnbondConfirmRelaychainViewModelState(
            chainAsset: data.asset, wallet: data.wallet, dataValidatingFactory: data.validation.factory,
            inputAmount: amount, callFactory: calls
        )
        state.setStateListener(output)
        try state.didReceiveStakingLedger(result: .success(data.ledger(10000)))
        state.didReceiveController(result: .success(data.validation.account()))
        state.didReceiveStashItem(result: .success(StashItem(stash: "synthetic-stash", controller: "synthetic-controller")))
        state.didReceiveExistentialDeposit(result: .success(200))
        state.didReceiveMinBonded(result: .success(1000))
        output.events = []
        return state
    }

    func pool(amount: Decimal = 12) throws -> StakingUnbondConfirmPoolViewModelState {
        let state = StakingUnbondConfirmPoolViewModelState(
            chainAsset: data.asset, wallet: data.wallet, dataValidatingFactory: data.validation.factory,
            inputAmount: amount, callFactory: calls
        )
        state.setStateListener(output)
        try state.didReceive(stakeInfo: data.member())
        output.events = []
        return state
    }

    func parachain(amount: Decimal = 12, collator: Bool = false, revoke: Bool = false) throws -> StakingUnbondConfirmParachainViewModelState {
        let owner = collator ? try data.accountId() : Data(repeating: 7, count: 32)
        let candidate = try ParachainStakingCandidateInfo(
            address: "synthetic-collator", owner: owner, amount: AmountDecimal(value: 100),
            metadata: nil, identity: nil, subqueryData: nil
        )
        let state = StakingUnbondConfirmParachainViewModelState(
            chainAsset: data.asset, wallet: data.wallet, dataValidatingFactory: data.validation.factory,
            inputAmount: amount, candidate: candidate,
            delegation: ParachainStakingDelegation(owner: owner, amount: 10000), revoke: revoke, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func handle(_ mode: Mode, amount: Decimal = 12) throws -> UnbondConfirmationHandle {
        switch mode {
        case .relay:
            let state = try relay(amount: amount)
            return UnbondConfirmationHandle(state: state, account: state.didReceiveAccountInfo(result:), fee: state.didReceiveFee(result:), submit: state.didSubmitUnbonding(result:))
        case .pool:
            let state = try pool(amount: amount)
            return UnbondConfirmationHandle(state: state, account: state.didReceiveAccountInfo(result:), fee: state.didReceiveFee(result:), submit: state.didSubmitUnbonding(result:))
        case .parachain:
            let state = try parachain(amount: amount)
            return UnbondConfirmationHandle(state: state, account: state.didReceiveAccountInfo(result:), fee: state.didReceiveFee(result:), submit: state.didSubmitUnbonding(result:))
        }
    }

    func build(_ state: StakingUnbondConfirmViewModelState, old: Bool = false) throws -> SelectConfirmBuilder {
        calls.clear()
        let builder = SelectConfirmBuilder()
        let result = try XCTUnwrap(old ? state.builderClosureOld : state.builderClosure)(builder)
        XCTAssertTrue(result === builder)
        return builder
    }

    func check(_ state: StakingUnbondConfirmViewModelState, _ index: Int, _ problem: String?, file: StaticString = #filePath, line: UInt = #line) {
        data.validation.check(state.validators(using: data.validation.locale)[index], problem, file: file, line: line)
    }
}

struct UnbondConfirmationHandle {
    let state: StakingUnbondConfirmViewModelState
    let account: (Result<AccountInfo?, Error>) -> Void
    let fee: (Result<RuntimeDispatchInfo, Error>) -> Void
    let submit: (Result<String, Error>) -> Void
}

final class UnbondConfirmationOutput: StakingUnbondConfirmModelStateListener {
    var events: [String] = []
    var errors: [Error] = []
    var submissions: [Result<String, Error>] = []
    func didReceiveError(error: Error) {
        errors.append(error)
    }

    func didSubmitUnbonding(result: Result<String, Error>) {
        submissions.append(result)
    }

    func provideFeeViewModel() {
        events.append("fee")
    }

    func provideAssetViewModel() {
        events.append("asset")
    }

    func provideConfirmationViewModel() {
        events.append("confirmation")
    }

    func refreshFeeIfNeeded() {
        events.append("estimate")
    }

    func didReceiveFeeError() {
        events.append("fee-error")
    }
}

final class UnbondConfirmationCalls: SubstrateCallFactoryDefault {
    var amounts: [BigUInt] = []
    var accounts: [Data] = []
    var payees: [RewardDestinationArg] = []
    init() {
        super.init(runtimeService: DummyRuntimeProvider())
    }

    func clear() {
        amounts = []; accounts = []; payees = []
    }

    override func chill() -> any RuntimeCallable {
        RuntimeCall(moduleName: "recorded", callName: "chill")
    }

    override func unbond(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount); return RuntimeCall(moduleName: "recorded", callName: "unbond")
    }

    override func setPayee(for destination: RewardDestinationArg) -> any RuntimeCallable {
        payees.append(destination); return RuntimeCall(moduleName: "recorded", callName: "setPayee")
    }

    override func poolUnbond(accountId: Data, amount: BigUInt) -> any RuntimeCallable {
        accounts.append(accountId); amounts.append(amount); return RuntimeCall(moduleName: "recorded", callName: "poolUnbond")
    }

    override func poolUnbondOld(accountId: Data, amount: BigUInt) -> any RuntimeCallable {
        accounts.append(accountId); amounts.append(amount); return RuntimeCall(moduleName: "recorded", callName: "poolUnbondOld")
    }

    override func scheduleRevokeDelegation(candidate: Data) -> any RuntimeCallable {
        accounts.append(candidate); return RuntimeCall(moduleName: "recorded", callName: "revoke")
    }

    override func scheduleDelegatorBondLess(candidate: Data, amount: BigUInt) -> any RuntimeCallable {
        accounts.append(candidate); amounts.append(amount); return RuntimeCall(moduleName: "recorded", callName: "delegatorLess")
    }

    override func scheduleCandidateBondLess(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount); return RuntimeCall(moduleName: "recorded", callName: "candidateLess")
    }
}
