import BigInt
import Foundation
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class BondMoreConfirmationFixture {
    enum Mode: CaseIterable { case relay, pool }
    let data = UnbondStateFixture()
    let output = BondMoreConfirmationOutput()
    let calls = BondMoreConfirmationCalls()
    let amount = Decimal(1234) / 100
    var balanceFactory: BalanceViewModelFactory {
        BalanceViewModelFactory(targetAssetInfo: data.asset.asset.displayInfo, selectedMetaAccount: data.wallet)
    }

    func relay() -> StakingBondMoreConfirmationRelaychainViewModelState {
        let state = StakingBondMoreConfirmationRelaychainViewModelState(
            chainAsset: data.asset, wallet: data.wallet, amount: amount,
            dataValidatingFactory: data.validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func pool() -> StakingBondMoreConfirmationPoolViewModelState {
        let state = StakingBondMoreConfirmationPoolViewModelState(
            chainAsset: data.asset, wallet: data.wallet, amount: amount,
            dataValidatingFactory: data.validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func handle(_ mode: Mode) throws -> BondMoreConfirmationHandle {
        switch mode {
        case .relay:
            let state = relay()
            return BondMoreConfirmationHandle(state: state, fee: state.didReceiveFee(result:), account: state.didReceiveAccountInfo(result:), submit: state.didSubmitBonding(result:))
        case .pool:
            let state = pool()
            return BondMoreConfirmationHandle(state: state, fee: state.didReceiveFee(result:), account: state.didReceiveAccountInfo(result:), submit: state.didSubmitBonding(result:))
        }
    }

    func factory(_ mode: Mode, icons: IconGenerating = ValidatorInfoIconProbe()) -> StakingBondMoreConfirmViewModelFactoryProtocol {
        switch mode {
        case .relay:
            return StakingBondMoreConfirmRelaychainViewModelFactory(chainAsset: data.asset, iconGenerator: icons, balanceViewModelFactory: balanceFactory)
        case .pool:
            return StakingBondMoreConfirmPoolViewModelFactory(chainAsset: data.asset, iconGenerator: icons, balanceViewModelFactory: balanceFactory)
        }
    }
}

struct BondMoreConfirmationHandle {
    let state: StakingBondMoreConfirmationViewModelState
    let fee: (Result<RuntimeDispatchInfo, Error>) -> Void
    let account: (Result<AccountInfo?, Error>) -> Void
    let submit: (Result<String, Error>) -> Void
}

final class BondMoreConfirmationOutput: StakingBondMoreConfirmationModelStateListener {
    var events: [String] = []
    var errors: [Error] = []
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

    func refreshFeeIfNeeded() {
        events.append("estimate")
    }

    func didReceiveError(error: Error) {
        errors.append(error)
    }

    func didSubmitBonding(result: Result<String, Error>) {
        submissions.append(result)
    }
}

final class BondMoreConfirmationCalls: SubstrateCallFactoryDefault {
    var amounts: [BigUInt] = []
    var candidates: [Data] = []
    init() {
        super.init(runtimeService: DummyRuntimeProvider())
    }

    override func bondExtra(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount)
        return RuntimeCall(moduleName: "recorded", callName: "bondExtra")
    }

    override func poolBondMore(amount: BigUInt) -> any RuntimeCallable {
        amounts.append(amount)
        return RuntimeCall(moduleName: "recorded", callName: "poolBondMore", args: amount)
    }
}
