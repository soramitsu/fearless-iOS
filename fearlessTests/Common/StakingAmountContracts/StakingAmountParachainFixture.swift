import BigInt
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class StakingAmountParachainFixture {
    let asset = SendPresenterFixture.chainAsset(chainId: "amount-para", symbol: "UNIT", precision: 2)
    let wallet: fearless.MetaAccountModel
    let messages = StakingValidatorPresenter()
    let validationView = StakingValidatorView()
    let validationDelegate = StakingValidatorDelegate()
    let calls = SelectConfirmCallProbe()
    let output = StakingAmountStateOutput()
    let state: StakingAmountParachainViewModelState
    let factory: StakingAmountParachainViewModelFactory

    init(amount: Decimal? = 10, account: Data? = Data(repeating: 1, count: 32)) {
        wallet = PoolInfoFixture.wallet(account)
        let balance = BalanceViewModelFactory(targetAssetInfo: asset.assetDisplayInfo, selectedMetaAccount: wallet)
        let validation = StakingDataValidatingFactory(presentable: messages, balanceFactory: balance)
        validation.view = validationView
        state = StakingAmountParachainViewModelState(
            dataValidatingFactory: validation, wallet: wallet, chainAsset: asset, amount: amount,
            callFactory: calls, rewardChainAsset: nil
        )
        factory = StakingAmountParachainViewModelFactory(
            balanceViewModelFactory: balance,
            rewardDestViewModelFactory: RewardDestinationViewModelFactory(
                balanceViewModelFactory: balance, iconGenerator: UniversalIconGenerator(), chainAsset: asset
            ), accountViewModelFactory: AccountViewModelFactory(iconGenerator: UniversalIconGenerator()), wallet: wallet
        )
        state.setStateListener(output)
        validationView.onPresent = { [weak messages] in messages?.messages.append($0) }
    }

    func balance(_ value: Decimal = 100, fee: BigUInt = 100, deposit: BigUInt = 200) {
        state.updateBalance(value)
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: fee))
        state.didReceive(minimalBalance: deposit)
    }

    func network(minimum: BigUInt = 500) {
        state.didReceive(networkStakingInfo: .parachain(
            baseInfo: BaseStakingInfo(lockUpPeriod: 2, minimalBalance: 200, minStakeAmongActiveNominators: minimum),
            parachainInfo: ParachainStakingInfo(rewardPaymentDelay: 2)
        ))
    }

    func ready() {
        balance(); network()
    }

    func validators() -> [DataValidationProblem?] {
        state.validators(using: Locale(identifier: "en")).map { $0.validate(notifying: validationDelegate) }
    }

    func build() throws -> SelectConfirmBuilder {
        let builder = SelectConfirmBuilder()
        _ = try state.feeExtrinsicBuilderClosure(builder)
        return builder
    }
}
