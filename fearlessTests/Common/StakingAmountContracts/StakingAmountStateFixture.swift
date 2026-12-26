import BigInt
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class StakingAmountStateFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "amount-relay", symbol: "UNIT", precision: 2)
    let wallet: fearless.MetaAccountModel
    let messages = StakingValidatorPresenter()
    let validationView = StakingValidatorView()
    let validationDelegate = StakingValidatorDelegate()
    let calls = SelectConfirmCallProbe()
    let output = StakingAmountStateOutput()
    let state: StakingAmountRelaychainViewModelState
    let factory: StakingAmountRelaychainViewModelFactory

    init(amount: Decimal? = 10, account: Data? = Data(repeating: 1, count: 32)) {
        wallet = PoolInfoFixture.wallet(account)
        let balance = BalanceViewModelFactory(targetAssetInfo: asset.assetDisplayInfo, selectedMetaAccount: wallet)
        let validation = StakingDataValidatingFactory(presentable: messages, balanceFactory: balance)
        validation.view = validationView
        state = StakingAmountRelaychainViewModelState(
            dataValidatingFactory: validation, wallet: wallet, chainAsset: asset, amount: amount,
            callFactory: calls, rewardChainAsset: nil
        )
        factory = StakingAmountRelaychainViewModelFactory(
            balanceViewModelFactory: balance, rewardDestViewModelFactory: RewardDestinationViewModelFactory(
                balanceViewModelFactory: balance, iconGenerator: UniversalIconGenerator(), chainAsset: asset
            ), chainAsset: asset, wallet: wallet
        )
        state.setStateListener(output)
        validationView.onPresent = { [weak messages] in messages?.messages.append($0) }
    }

    func balance(_ value: Decimal = 100, fee: BigUInt = 100, deposit: BigUInt = 200) {
        state.updateBalance(value)
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: fee))
        state.didReceive(minimalBalance: deposit)
    }

    func build() throws -> SelectConfirmBuilder {
        let builder = SelectConfirmBuilder()
        _ = try state.feeExtrinsicBuilderClosure(builder)
        return builder
    }

    func ready() {
        balance()
        state.didReceive(minimumBond: 500)
        state.didReceive(counterForNominators: 2)
        state.didReceive(maxNominatorsCount: 100)
        state.didReceive(networkStakingInfo: .relaychain(
            baseInfo: BaseStakingInfo(lockUpPeriod: 28, minimalBalance: 200, minStakeAmongActiveNominators: 100),
            relaychainInfo: RelaychainStakingInfo(
                stakingDuration: StakingDuration(session: 600, era: 3600, unlocking: 100_800),
                totalStake: 100_000, activeNominatorsCount: 2
            )
        ))
    }

    func validators() -> [DataValidationProblem?] {
        state.validators(using: Locale(identifier: "en")).map { $0.validate(notifying: validationDelegate) }
    }
}

final class StakingAmountStateOutput: StakingAmountModelStateListener {
    var updates = 0
    var rewardUpdates = 0
    func modelStateDidChanged(viewModelState _: StakingAmountViewModelState) {
        updates += 1
    }

    func provideYourRewardDestinationViewModel(viewModelState _: StakingAmountViewModelState) {
        rewardUpdates += 1
    }
}
