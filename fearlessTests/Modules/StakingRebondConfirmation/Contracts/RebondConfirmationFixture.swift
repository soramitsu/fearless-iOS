import BigInt
import Foundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class RebondConfirmationFixture {
    enum Mode: CaseIterable { case relay, parachain }
    let data = UnbondStateFixture()
    let output = RebondConfirmationOutput()
    let calls = RebondConfirmationCalls()

    func ledger() throws -> StakingLedger {
        try data.decode(StakingLedger.self, [
            "stash": data.accountId().base64EncodedString(), "total": "10900", "active": "10000",
            "unlocking": [["value": "200", "era": "5"], ["value": "300", "era": "7"], ["value": "400", "era": "10"]]
        ])
    }

    func relay(_ variant: SelectedRebondVariant = .all, ready: Bool = true) throws -> StakingRebondConfirmationRelaychainViewModelState {
        let state = StakingRebondConfirmationRelaychainViewModelState(
            chainAsset: data.asset, wallet: data.wallet, logger: nil, variant: variant,
            dataValidatingFactory: data.validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        if ready {
            try state.didReceiveStakingLedger(result: .success(ledger()))
            state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 5)))
            state.didReceiveController(result: .success(data.validation.account()))
            state.didReceiveStashItem(result: .success(StashItem(stash: "synthetic-stash", controller: "synthetic-controller")))
        }
        output.events = []
        return state
    }

    func parachain(collator: Bool = false, revoke: Bool = false) throws -> StakingRebondConfirmationParachainViewModelState {
        let owner = collator ? try data.accountId() : Data(repeating: 7, count: 32)
        let candidate = ParachainStakingCandidateInfo(
            address: "synthetic-collator", owner: owner, amount: AmountDecimal(value: 100),
            metadata: nil, identity: nil, subqueryData: nil
        )
        let info = ParachainStakingDelegationInfo(
            delegation: ParachainStakingDelegation(owner: owner, amount: 10000), collator: candidate
        )
        let request = try data.decode(ParachainStakingScheduledRequest.self, [
            "delegator": data.accountId().base64EncodedString(), "whenExecutable": "20",
            "action": [revoke ? "Revoke" : "Decrease", "1234"]
        ])
        let state = StakingRebondConfirmationParachainViewModelState(
            delegation: info, request: request, wallet: data.wallet, chainAsset: data.asset,
            dataValidatingFactory: data.validation.factory, logger: nil, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func handle(_ mode: Mode) throws -> RebondConfirmationHandle {
        switch mode {
        case .relay:
            let state = try relay()
            return RebondConfirmationHandle(
                state: state,
                fee: { state.fee },
                balance: { state.balance },
                receiveFee: state.didReceiveFee(result:),
                receiveAccount: state.didReceiveAccountInfo(result:),
                submit: state.didSubmitRebonding(result:)
            )
        case .parachain:
            let state = try parachain()
            return RebondConfirmationHandle(
                state: state,
                fee: { state.fee },
                balance: { state.balance },
                receiveFee: state.didReceiveFee(result:),
                receiveAccount: state.didReceiveAccountInfo(result:),
                submit: state.didSubmitRebonding(result:)
            )
        }
    }

    func build(_ state: StakingRebondConfirmationViewModelState) throws -> SelectConfirmBuilder {
        calls.amounts = []; calls.accounts = []
        let builder = SelectConfirmBuilder()
        XCTAssertTrue(try XCTUnwrap(state.builderClosure)(builder) === builder)
        return builder
    }
}

struct RebondConfirmationHandle {
    let state: StakingRebondConfirmationViewModelState
    let fee: () -> Decimal?
    let balance: () -> Decimal?
    let receiveFee: (Result<RuntimeDispatchInfo, Error>) -> Void
    let receiveAccount: (Result<AccountInfo?, Error>) -> Void
    let submit: (Result<String, Error>) -> Void
}

final class RebondConfirmationOutput: StakingRebondConfirmationModelStateListener {
    var events: [String] = []
    var submissions: [Result<String, Error>] = []
    func provideFeeViewModel() {
        events.append("fee")
    }

    func provideAssetViewModel() {
        events.append("asset")
    }

    func provideConfirmationViewModel() {
        events.append("confirmation")
    }

    func feeParametersDidChanged() {
        events.append("estimate")
    }

    func didSubmitRebonding(result: Result<String, Error>) {
        submissions.append(result)
    }
}

final class RebondConfirmationCalls: SubstrateCallFactoryDefault {
    var amounts: [BigUInt] = []
    var accounts: [Data] = []
    init() {
        super.init(runtimeService: DummyRuntimeProvider())
    }

    override func rebond(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount)
        return RuntimeCall(moduleName: "recorded", callName: "rebond")
    }

    override func cancelCandidateBondLess() -> any RuntimeCallable {
        RuntimeCall(moduleName: "recorded", callName: "cancelCandidate")
    }

    override func cancelDelegationRequest(candidate: Data) -> any RuntimeCallable {
        accounts.append(candidate)
        return RuntimeCall(moduleName: "recorded", callName: "cancelDelegation")
    }
}
