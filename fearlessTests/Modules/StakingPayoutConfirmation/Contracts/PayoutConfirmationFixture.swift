import BigInt
import Foundation
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class PayoutConfirmationFixture {
    enum Mode: CaseIterable { case relay, pool }
    let data = UnbondStateFixture()
    let output = PayoutConfirmationOutput()
    let calls = PayoutConfirmationCalls()
    var balanceFactory: BalanceViewModelFactory {
        BalanceViewModelFactory(targetAssetInfo: data.asset.asset.displayInfo, selectedMetaAccount: data.wallet)
    }

    func relay() -> StakingPayoutConfirmationRelaychainViewModelState {
        let state = StakingPayoutConfirmationRelaychainViewModelState(
            chainAsset: data.asset, wallet: data.wallet, logger: nil,
            dataValidatingFactory: data.validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func pool() -> StakingPayoutConfirmationPoolViewModelState {
        let state = StakingPayoutConfirmationPoolViewModelState(
            chainAsset: data.asset, wallet: data.wallet, logger: nil,
            dataValidatingFactory: data.validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func handle(_ mode: Mode) -> PayoutConfirmationHandle {
        switch mode {
        case .relay:
            let state = relay()
            return PayoutConfirmationHandle(
                state: state,
                quote: { state.didReceiveFee(result: .success(Decimal(125) / 100)) },
                failQuote: { state.didReceiveFee(result: .failure($0)) },
                account: { state.didReceiveAccountInfo(result: $0, chainAsset: self.data.asset) },
                reward: { state.didRecieve(account: self.data.validation.account(), rewardAmount: $0) },
                start: state.didStartPayout, fail: state.didFailPayout(error:)
            )
        case .pool:
            let state = pool()
            return PayoutConfirmationHandle(
                state: state,
                quote: { state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125))) },
                failQuote: { state.didReceiveFee(result: .failure($0)) },
                account: state.didReceiveAccountInfo(result:),
                reward: { state.didRecieve(account: self.data.validation.account(), rewardAmount: $0) },
                start: state.didStartPayout, fail: state.didFailPayout(error:)
            )
        }
    }

    func relayFactory() -> StakingPayoutConfirmationRelaychainViewModelFactory {
        StakingPayoutConfirmationRelaychainViewModelFactory(
            chainAsset: data.asset, balanceViewModelFactory: balanceFactory, iconGenerator: ValidatorInfoIconProbe()
        )
    }

    func poolFactory() -> StakingPayoutConfirmationPoolViewModelFactory {
        StakingPayoutConfirmationPoolViewModelFactory(
            chainAsset: data.asset, balanceViewModelFactory: balanceFactory, iconGenerator: ValidatorInfoIconProbe()
        )
    }
}

struct PayoutConfirmationHandle {
    let state: StakingPayoutConfirmationViewModelState
    let quote: () -> Void
    let failQuote: (Error) -> Void
    let account: (Result<AccountInfo?, Error>) -> Void
    let reward: (Decimal) -> Void
    let start: () -> Void
    let fail: (Error) -> Void
}

final class PayoutConfirmationOutput: StakingPayoutConfirmationModelStateListener {
    var events: [String] = []
    var errors: [Error] = []
    var hashes: [[String]] = []
    var results: [SubmitExtrinsicResult] = []
    func didReceiveError(error: Error) {
        errors.append(error)
    }

    func provideFee() {
        events.append("fee")
    }

    func provideViewModel() {
        events.append("view")
    }

    func didStartPayout() {
        events.append("start")
    }

    func didCompletePayout(txHashes: [String]) {
        hashes.append(txHashes)
    }

    func didCompletePayout(result: SubmitExtrinsicResult) {
        results.append(result)
    }

    func didFailPayout(error: Error) {
        errors.append(error)
    }
}

final class PayoutConfirmationCalls: SubstrateCallFactoryDefault {
    init() {
        super.init(runtimeService: DummyRuntimeProvider())
    }

    override func claimPoolRewards() -> any RuntimeCallable {
        RuntimeCall(moduleName: "recorded", callName: "claimPoolRewards")
    }
}
