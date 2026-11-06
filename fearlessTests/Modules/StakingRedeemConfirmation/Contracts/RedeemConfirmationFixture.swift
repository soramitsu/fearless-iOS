import BigInt
import Foundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class RedeemConfirmationFixture {
    enum Mode: CaseIterable { case relay, pool, parachain }
    let data = UnbondStateFixture()
    let output = RedeemConfirmationOutput()
    let calls = RedeemConfirmationCalls()

    func relay(ready: Bool = true) throws -> StakingRedeemConfirmationRelaychainViewModelState {
        let state = StakingRedeemConfirmationRelaychainViewModelState(
            chainAsset: data.asset, wallet: data.wallet, dataValidatingFactory: data.validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        if ready {
            try state.didReceiveStakingLedger(result: .success(data.ledger(10000)))
            state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 7)))
            state.didReceiveController(result: .success(data.validation.account()))
            state.didReceiveStashItem(result: .success(StashItem(stash: "synthetic-stash", controller: "synthetic-controller")))
            state.didReceiveSlashingSpans(result: .success(nil))
        }
        output.events = []
        return state
    }

    func pool(ready: Bool = true) throws -> StakingRedeemConfirmationPoolViewModelState {
        let state = StakingRedeemConfirmationPoolViewModelState(
            chainAsset: data.asset, wallet: data.wallet, dataValidatingFactory: data.validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        if ready {
            try state.didReceiveStakeInfo(result: .success(data.member()))
            state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 7)))
            state.didReceiveSlashingSpans(result: .success(nil))
        }
        output.events = []
        return state
    }

    func parachain() throws -> StakingRedeemConfirmationParachainViewModelState {
        let owner = Data(repeating: 7, count: 32)
        let candidate = ParachainStakingCandidateInfo(
            address: "synthetic-collator", owner: owner, amount: AmountDecimal(value: 100),
            metadata: nil, identity: nil, subqueryData: nil
        )
        let state = StakingRedeemConfirmationParachainViewModelState(
            chainAsset: data.asset, wallet: data.wallet, dataValidatingFactory: data.validation.factory,
            delegation: ParachainStakingDelegation(owner: owner, amount: 10000), collator: candidate,
            readyForRevoke: 1234, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func handle(_ mode: Mode) throws -> RedeemConfirmationHandle {
        switch mode {
        case .relay:
            let state = try relay()
            return RedeemConfirmationHandle(state: state, feeIndex: 1, fee: state.didReceiveFee(result:), account: state.didReceiveAccountInfo(result:), submit: state.didSubmitRedeeming(result:))
        case .pool:
            let state = try pool()
            return RedeemConfirmationHandle(state: state, feeIndex: 0, fee: state.didReceiveFee(result:), account: state.didReceiveAccountInfo(result:), submit: state.didSubmitRedeeming(result:))
        case .parachain:
            let state = try parachain()
            return RedeemConfirmationHandle(state: state, feeIndex: 0, fee: state.didReceiveFee(result:), account: state.didReceiveAccountInfo(result:), submit: state.didSubmitRedeeming(result:))
        }
    }

    func build(_ state: StakingRedeemConfirmationViewModelState) throws -> SelectConfirmBuilder {
        calls.spans = []; calls.accounts = []
        let builder = SelectConfirmBuilder()
        let result = try XCTUnwrap(state.builderClosure)(builder)
        XCTAssertTrue(result === builder)
        return builder
    }

    func check(_ h: RedeemConfirmationHandle, balance: Bool = false, _ error: String?, file: StaticString = #filePath, line: UInt = #line) {
        data.validation.check(h.state.validators(using: data.validation.locale)[h.feeIndex + (balance ? 1 : 0)], error, file: file, line: line)
    }
}

struct RedeemConfirmationHandle {
    let state: StakingRedeemConfirmationViewModelState
    let feeIndex: Int
    let fee: (Result<RuntimeDispatchInfo, Error>) -> Void
    let account: (Result<AccountInfo?, Error>) -> Void
    let submit: (Result<String, Error>) -> Void
}

final class RedeemConfirmationOutput: StakingRedeemConfirmationModelStateListener {
    var events: [String] = []
    var errors: [Error] = []
    var submissions: [Result<String, Error>] = []
    func didReceiveError(error: Error) {
        errors.append(error)
    }

    func didSubmitRedeeming(result: Result<String, Error>) {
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
}

final class RedeemConfirmationCalls: SubstrateCallFactoryDefault {
    var spans: [UInt32] = []
    var accounts: [Data] = []
    init() {
        super.init(runtimeService: DummyRuntimeProvider())
    }

    override func withdrawUnbonded(for numberOfSlashingSpans: UInt32) -> any RuntimeCallable {
        spans.append(numberOfSlashingSpans)
        return RuntimeCall(moduleName: "recorded", callName: "withdraw")
    }

    override func poolWithdrawUnbonded(accountId: Data, numSlashingSpans: UInt32) -> any RuntimeCallable {
        spans.append(numSlashingSpans); accounts.append(accountId)
        return RuntimeCall(moduleName: "recorded", callName: "poolWithdraw")
    }

    override func executeDelegationRequest(delegator: Data, collator: Data) -> any RuntimeCallable {
        accounts.append(delegator); accounts.append(collator)
        return RuntimeCall(moduleName: "recorded", callName: "executeDelegation")
    }
}
