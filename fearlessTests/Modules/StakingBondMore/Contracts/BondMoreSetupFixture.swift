import BigInt
import Foundation
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class BondMoreSetupFixture {
    enum Mode: CaseIterable { case relay, pool, delegator, collator }
    let data = UnbondStateFixture()
    let output = BondMoreSetupOutput()
    let calls = BondMoreSetupCalls()
    var balanceFactory: BalanceViewModelFactory {
        BalanceViewModelFactory(targetAssetInfo: data.asset.asset.displayInfo, selectedMetaAccount: data.wallet)
    }

    func relay() -> StakingBondMoreRelaychainViewModelState {
        let state = StakingBondMoreRelaychainViewModelState(chainAsset: data.asset, dataValidatingFactory: data.validation.factory, callFactory: calls)
        state.setStateListener(output)
        return state
    }

    func pool() -> StakingBondMorePoolViewModelState {
        let state = StakingBondMorePoolViewModelState(chainAsset: data.asset, wallet: data.wallet, dataValidatingFactory: data.validation.factory, callFactory: calls)
        state.setStateListener(output)
        return state
    }

    func parachain(collator: Bool = false) throws -> StakingBondMoreParachainViewModelState {
        let candidate = try ParachainStakingCandidateInfo(
            address: "setup-collator", owner: collator ? data.accountId() : Data(repeating: 7, count: 32),
            amount: AmountDecimal(value: 100), metadata: nil, identity: nil, subqueryData: nil
        )
        let state = StakingBondMoreParachainViewModelState(chainAsset: data.asset, wallet: data.wallet, dataValidatingFactory: data.validation.factory, candidate: candidate, callFactory: calls)
        state.setStateListener(output)
        return state
    }

    func handle(_ mode: Mode) throws -> BondMoreSetupHandle {
        switch mode {
        case .relay:
            let state = relay()
            return BondMoreSetupHandle(state: state, account: state.didReceiveAccountInfo(result:), fee: state.didReceiveFee(result:), deposit: state.didReceiveExistentialDeposit(result:), serviceUpdated: state.extrinsicServiceUpdated)
        case .pool:
            let state = pool()
            return BondMoreSetupHandle(state: state, account: state.didReceiveAccountInfo(result:), fee: state.didReceiveFee(result:), deposit: state.didReceiveExistentialDeposit(result:), serviceUpdated: state.extrinsicServiceUpdated)
        case .delegator, .collator:
            let state = try parachain(collator: mode == .collator)
            return BondMoreSetupHandle(state: state, account: state.didReceiveAccountInfo(result:), fee: state.didReceiveFee(result:), deposit: state.didReceiveExistentialDeposit(result:), serviceUpdated: state.extrinsicServiceUpdated)
        }
    }

    func factory(_ mode: Mode, icons: IconGenerating = ValidatorInfoIconProbe()) -> StakingBondMoreViewModelFactoryProtocol {
        let account = AccountViewModelFactory(iconGenerator: icons)
        switch mode {
        case .relay: return StakingBondMoreRelaychainViewModelFactory(accountViewModelFactory: account)
        case .pool: return StakingBondMorePoolViewModelFactory(accountViewModelFactory: account)
        case .delegator, .collator: return StakingBondMoreParachainViewModelFactory(accountViewModelFactory: account)
        }
    }
}

struct BondMoreSetupHandle {
    let state: StakingBondMoreViewModelState
    let account: (Result<AccountInfo?, Error>) -> Void
    let fee: (Result<RuntimeDispatchInfo, Error>) -> Void
    let deposit: (Result<BigUInt, Error>) -> Void
    let serviceUpdated: () -> Void

    func fund(_ data: UnbondStateFixture) {
        account(.success(data.account()))
        fee(.success(RuntimeDispatchInfo(feeValue: 125)))
        deposit(.success(200))
    }
}

final class BondMoreSetupOutput: StakingBondMoreModelStateListener {
    var events: [String] = []
    var errors: [Error] = []
    var estimates: [String?] = []
    func didReceiveError(error: Error) {
        errors.append(error)
    }

    func didReceiveInsufficientlyFundsError() {
        events.append("insufficient")
    }

    func feeParametersDidChanged(viewModelState: StakingBondMoreViewModelState) {
        events.append("estimate"); estimates.append(viewModelState.feeReuseIdentifier)
    }

    func provideAmountInputViewModel() {
        events.append("input")
    }

    func provideFee() {
        events.append("fee")
    }

    func provideAsset() {
        events.append("asset")
    }

    func provideAccountViewModel() {
        events.append("account")
    }

    func provideCollatorViewModel() {
        events.append("collator")
    }
}

final class BondMoreSetupCalls: SubstrateCallFactoryDefault {
    var amounts: [BigUInt] = []
    var candidates: [Data] = []
    init() {
        super.init(runtimeService: DummyRuntimeProvider())
    }

    override func bondExtra(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount); return RuntimeCall(moduleName: "recorded", callName: "bondExtra")
    }

    override func poolBondMore(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount); return RuntimeCall(moduleName: "recorded", callName: "poolBondMore")
    }

    override func delegatorBondMore(candidate: Data, amount: BigUInt) -> any RuntimeCallable {
        candidates.append(candidate); amounts.append(amount); return RuntimeCall(moduleName: "recorded", callName: "delegatorBondMore")
    }

    override func candidateBondMore(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount); return RuntimeCall(moduleName: "recorded", callName: "candidateBondMore")
    }
}
