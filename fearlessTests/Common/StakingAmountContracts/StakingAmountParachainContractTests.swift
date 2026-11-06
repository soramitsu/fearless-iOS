import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class StakingAmountParachainContractTests: XCTestCase {
    func testAbsentAmountHasNoBondingReview() {
        let f = StakingAmountParachainFixture(amount: nil)
        XCTAssertNil(f.state.amount)
        XCTAssertNil(f.state.bonding)
    }

    func testAbsoluteAmountIsPreservedInBondingReview() {
        let f = StakingAmountParachainFixture(amount: Decimal(string: "12.34"))
        f.balance()
        XCTAssertEqual(f.state.bonding?.amount, Decimal(string: "12.34"))
    }

    func testBondingPaysRewardsToTheCurrentWalletAccount() {
        let f = StakingAmountParachainFixture()
        guard case let .payout(account) = f.state.bonding?.rewardDestination else { return XCTFail("Missing reward account") }
        XCTAssertEqual(account.accountId, f.wallet.fetch(for: f.asset.chain.accountRequest())?.accountId)
        XCTAssertNil(f.state.payoutAccount, "Parachain rewards cannot select a separate payout account")
    }

    func testMissingWalletAccountPreventsBondingReview() {
        let f = StakingAmountParachainFixture(account: nil)
        XCTAssertNil(f.state.bonding)
    }

    func testHalfBalanceReservesFeeAndExistentialDeposit() {
        let f = StakingAmountParachainFixture(); f.balance(); f.state.selectAmountPercentage(0.5)
        XCTAssertEqual(f.state.amount, Decimal(string: "48.5"))
    }

    func testFullBalanceReservesFeeAndExistentialDeposit() {
        let f = StakingAmountParachainFixture(); f.balance(); f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 97)
    }

    func testDisplayedPercentageUpdatesAfterBalanceChange() {
        let f = StakingAmountParachainFixture(); f.balance(); f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 97)
        f.state.updateBalance(50)
        XCTAssertEqual(f.state.amount, 47)
        XCTAssertEqual(f.state.bonding?.amount, 47)
    }

    func testDisplayedPercentageUpdatesAfterFeeChange() {
        let f = StakingAmountParachainFixture(); f.balance(); f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 97)
        f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 500))
        XCTAssertEqual(f.state.amount, 93)
    }

    func testDisplayedPercentageUpdatesAfterDepositChange() {
        let f = StakingAmountParachainFixture(); f.balance(); f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 97)
        f.state.didReceive(minimalBalance: 1000)
        XCTAssertEqual(f.state.amount, 89)
    }

    func testReadingInitialAbsoluteAmountDoesNotFreezeLaterPercentageBalance() {
        let f = StakingAmountParachainFixture(amount: 10)
        XCTAssertEqual(f.state.amount, 10)
        f.balance(); f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 97)
    }

    func testPercentageSelectedBeforeBalanceArrivalUsesTheNewBalance() {
        let f = StakingAmountParachainFixture(amount: nil); f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 0)
        f.balance()
        XCTAssertEqual(f.state.amount, 97)
    }

    func testLosingBalanceClearsPreviouslyDisplayedPercentageAmount() {
        let f = StakingAmountParachainFixture(); f.balance(); f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 97)
        f.state.updateBalance(nil)
        XCTAssertEqual(f.state.amount, 0)
    }

    func testReservesExceedingBalanceCannotCreateNegativeStake() {
        let f = StakingAmountParachainFixture(); f.balance(1, fee: 200, deposit: 200); f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 0)
    }

    func testTypingAbsoluteAmountReplacesPreviousPercentage() {
        let f = StakingAmountParachainFixture(); f.balance(); f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 97)
        f.state.updateAmount(12); f.state.updateBalance(200)
        XCTAssertEqual(f.state.amount, 12)
    }

    func testZeroPercentageClearsInitialAmount() {
        let f = StakingAmountParachainFixture(); f.balance(); f.state.selectAmountPercentage(0)
        XCTAssertEqual(f.state.amount, 0)
    }

    func testAbsoluteAmountDoesNotChangeWithFeeUpdates() {
        let f = StakingAmountParachainFixture(amount: 12); f.balance()
        XCTAssertEqual(f.state.amount, 12)
        f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 500))
        XCTAssertEqual(f.state.amount, 12)
    }

    func testFeeUsesAssetPrecisionAndNotifiesPresentation() {
        let f = StakingAmountParachainFixture(); f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 123))
        XCTAssertEqual(f.state.fee, Decimal(string: "1.23")); XCTAssertEqual(f.output.updates, 1)
    }

    func testUnrepresentableFeeClearsPriorEstimateAndNotifiesPresentation() {
        let f = StakingAmountParachainFixture(); f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 123))
        f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024))
        XCTAssertNil(f.state.fee); XCTAssertEqual(f.output.updates, 2)
    }

    func testContinueWaitsForDepositAndNetworkMinimum() {
        let f = StakingAmountParachainFixture()
        XCTAssertFalse(f.state.continueAvailable)
        f.balance(); XCTAssertFalse(f.state.continueAvailable)
        f.network(); XCTAssertTrue(f.state.continueAvailable)
    }

    func testNetworkArrivingBeforeDepositDoesNotEnableContinue() {
        let f = StakingAmountParachainFixture(); f.network()
        XCTAssertFalse(f.state.continueAvailable)
        f.state.didReceive(minimalBalance: 200); XCTAssertTrue(f.state.continueAvailable)
    }

    func testValidStakePassesRealMinimumAndDepositValidators() {
        let f = StakingAmountParachainFixture(); f.ready()
        XCTAssertEqual(f.validators().count, 3)
        XCTAssertTrue(f.validators().allSatisfy { $0 == nil })
    }

    func testStakeBelowActiveMinimumIsRejected() {
        let f = StakingAmountParachainFixture(amount: 4); f.ready()
        XCTAssertNotNil(f.validators()[0]); XCTAssertFalse(f.messages.messages.isEmpty)
    }

    func testStakeBelowSafetyMarginTriggersMinimumWarning() {
        let f = StakingAmountParachainFixture(amount: Decimal(string: "5.5")); f.ready()
        XCTAssertNil(f.validators()[0]); XCTAssertNotNil(f.validators()[1])
    }

    func testStakeCannotSpendTheExistentialDeposit() {
        let f = StakingAmountParachainFixture(amount: 99); f.ready()
        XCTAssertNotNil(f.validators()[2])
    }

    func testMissingAmountFailsMinimumValidation() {
        let f = StakingAmountParachainFixture(amount: nil); f.ready()
        XCTAssertNotNil(f.validators()[0])
    }

    func testEstimateBuildsOneMaximumSizedDelegation() throws {
        let f = StakingAmountParachainFixture(); let builder = try f.build()
        XCTAssertEqual(builder.calls, ["delegate"])
        let call = try XCTUnwrap(f.calls.delegations.last)
        XCTAssertEqual(call.amount, BigUInt(1_000_000_000))
        XCTAssertEqual(call.candidate.count, 20)
        XCTAssertEqual(call.candidateCount, UInt32.max)
        XCTAssertEqual(call.delegatorCount, UInt32.max)
    }

    func testEstimateDoesNotDependOnTheUserTypingAnAmount() throws {
        let f = StakingAmountParachainFixture(amount: nil)
        XCTAssertEqual(try f.build().calls, ["delegate"])
    }

    func testBuilderFailureIsNotReportedAsASuccessfulEstimate() {
        let f = StakingAmountParachainFixture(); let builder = SelectConfirmBuilder()
        builder.failure = NSError(domain: "parachain-estimate", code: 7)
        XCTAssertThrowsError(try f.state.feeExtrinsicBuilderClosure(builder)) {
            XCTAssertEqual(($0 as NSError).domain, "parachain-estimate")
            XCTAssertEqual(($0 as NSError).code, 7)
        }
    }

    func testSetupPublishesTheWalletRewardDestination() {
        let f = StakingAmountParachainFixture(); f.state.didSetup()
        XCTAssertEqual(f.output.rewardUpdates, 1); XCTAssertEqual(f.output.updates, 0)
    }

    func testReplacingListenerStopsUpdatingTheOldScreen() {
        let f = StakingAmountParachainFixture(); let next = StakingAmountStateOutput()
        f.state.setStateListener(next); f.state.didSetup(); f.network()
        XCTAssertEqual(f.output.rewardUpdates, 0); XCTAssertEqual(f.output.updates, 0)
        XCTAssertEqual(next.rewardUpdates, 1); XCTAssertEqual(next.updates, 1)
    }

    func testFactoryRejectsRelaychainState() {
        let f = StakingAmountParachainFixture(); let relay = StakingAmountStateFixture()
        XCTAssertNil(f.factory.buildViewModel(viewModelState: relay.state, priceData: nil, calculator: nil))
        XCTAssertNil(f.factory.buildYourRewardDestinationViewModel(viewModelState: relay.state, priceData: nil, calculator: nil))
    }

    func testFactoryMirrorsReadinessAndCurrentFeeWithoutRelaychainControls() throws {
        let f = StakingAmountParachainFixture()
        let initial = try XCTUnwrap(f.factory.buildViewModel(viewModelState: f.state, priceData: nil, calculator: nil))
        XCTAssertFalse(initial.continueAvailable); XCTAssertNil(initial.feeViewModel)
        f.ready()
        let ready = try XCTUnwrap(f.factory.buildViewModel(viewModelState: f.state, priceData: nil, calculator: nil))
        XCTAssertTrue(ready.continueAvailable); XCTAssertNotNil(ready.feeViewModel)
        XCTAssertNil(ready.inputViewModel); XCTAssertNil(ready.assetViewModel); XCTAssertNil(ready.rewardDestinationViewModel)
    }

    func testUnknownRewardsKeepWalletIdentityWithoutInventingReturns() throws {
        let f = StakingAmountParachainFixture()
        let resource = try XCTUnwrap(f.factory.buildYourRewardDestinationViewModel(viewModelState: f.state, priceData: nil, calculator: nil))
        let model = resource.value(for: Locale(identifier: "en"))
        XCTAssertEqual(model.accountViewModel.name, f.wallet.name)
        XCTAssertNotNil(model.accountViewModel.image)
        XCTAssertNil(model.payoutAmount); XCTAssertNil(model.payoutPercentage); XCTAssertNil(model.payoutPrice)
    }

    func testRealRewardCalculatorProducesPayoutPresentation() throws {
        let f = StakingAmountParachainFixture(amount: 10)
        let resource = try XCTUnwrap(f.factory.buildYourRewardDestinationViewModel(viewModelState: f.state, priceData: nil, calculator: RewardEngineFixture.parachain()))
        let model = resource.value(for: Locale(identifier: "en"))
        XCTAssertEqual(model.accountViewModel.name, f.wallet.name)
        XCTAssertNotNil(model.payoutAmount); XCTAssertNotNil(model.payoutPercentage)
        // RewardDestinationViewModel uses an empty label when no fiat quote exists.
        XCTAssertEqual(model.payoutPrice, "")
    }
}
