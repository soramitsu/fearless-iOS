import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class StakingAmountStateContractTests: XCTestCase {
    func testAbsentInitialAmountCannotCreateBondingReview() {
        let f = StakingAmountStateFixture(amount: nil)
        XCTAssertNil(f.state.amount)
        XCTAssertNil(f.state.bonding)
    }

    func testAbsoluteAmountIsPreservedForReview() {
        let f = StakingAmountStateFixture(amount: Decimal(string: "12.34"))
        f.balance()
        XCTAssertEqual(f.state.amount, Decimal(string: "12.34"))
        XCTAssertEqual(f.state.bonding?.amount, Decimal(string: "12.34"))
    }

    func testHalfBalanceReservesBothFeeAndExistentialDeposit() {
        let f = StakingAmountStateFixture()
        f.balance()
        f.state.selectAmountPercentage(0.5)
        XCTAssertEqual(f.state.amount, Decimal(string: "48.5"))
    }

    func testAllBalanceReservesBothFeeAndExistentialDeposit() {
        let f = StakingAmountStateFixture()
        f.balance()
        f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 97)
    }

    func testPercentageRecomputesWhenAvailableBalanceChanges() {
        let f = StakingAmountStateFixture()
        f.balance()
        f.state.selectAmountPercentage(1)
        f.state.updateBalance(50)
        XCTAssertEqual(f.state.amount, 47)
    }

    func testPercentageRecomputesWhenFeeChanges() {
        let f = StakingAmountStateFixture()
        f.balance()
        f.state.selectAmountPercentage(1)
        f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 200))
        XCTAssertEqual(f.state.amount, 96)
    }

    func testPercentageRecomputesWhenDepositChanges() {
        let f = StakingAmountStateFixture()
        f.balance()
        f.state.selectAmountPercentage(1)
        f.state.didReceive(minimalBalance: 500)
        XCTAssertEqual(f.state.amount, 94)
    }

    func testReservesLargerThanBalanceCannotProduceNegativePercentageAmount() {
        let f = StakingAmountStateFixture()
        f.balance(1, fee: 200, deposit: 200)
        f.state.selectAmountPercentage(1)
        XCTAssertEqual(f.state.amount, 0)
    }

    func testAbsoluteInputDoesNotDriftWhenFeeChanges() {
        let f = StakingAmountStateFixture(amount: 12)
        f.balance()
        f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 500))
        XCTAssertEqual(f.state.amount, 12)
    }

    func testTypingAnAmountReplacesThePreviousPercentage() {
        let f = StakingAmountStateFixture()
        f.balance()
        f.state.selectAmountPercentage(1)
        f.state.updateAmount(12)
        f.state.updateBalance(200)
        XCTAssertEqual(f.state.amount, 12)
    }

    func testZeroPercentageDoesNotReusePreviousAmount() {
        let f = StakingAmountStateFixture()
        f.balance()
        f.state.selectAmountPercentage(0)
        XCTAssertEqual(f.state.amount, 0)
    }

    func testDispatchFeeUsesAssetPrecisionAndUpdatesPresentation() {
        let f = StakingAmountStateFixture()
        f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 123))
        XCTAssertEqual(f.state.fee, Decimal(string: "1.23"))
        XCTAssertEqual(f.output.updates, 1)
    }

    func testUnrepresentableDispatchFeeClearsThePreviousEstimate() {
        let f = StakingAmountStateFixture()
        f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 123))
        f.state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024))
        XCTAssertNil(f.state.fee)
        XCTAssertFalse(f.state.continueAvailable)
    }

    func testContinueWaitsForAllRequiredNetworkInputs() {
        let f = StakingAmountStateFixture()
        XCTAssertFalse(f.state.continueAvailable)
        f.balance()
        XCTAssertFalse(f.state.continueAvailable)
        f.ready()
        XCTAssertTrue(f.state.continueAvailable)
    }

    func testMissingNominatorCountRevokesContinueReadiness() {
        let f = StakingAmountStateFixture()
        f.ready()
        f.state.didReceive(counterForNominators: nil)
        XCTAssertFalse(f.state.continueAvailable)
    }

    func testMissingBalanceRevokesContinueReadiness() {
        let f = StakingAmountStateFixture()
        f.ready()
        f.state.updateBalance(nil)
        XCTAssertFalse(f.state.continueAvailable)
    }

    func testFeeEstimateBuildsExactScaledBondWithCurrentController() throws {
        let f = StakingAmountStateFixture(amount: Decimal(string: "12.34"))
        let builder = try f.build()
        XCTAssertEqual(builder.calls, ["bond"])
        XCTAssertEqual(f.calls.bonds.last?.amount, 1234)
        XCTAssertEqual(f.calls.bonds.last?.controller, f.state.payoutAccount?.toAddress())
    }

    func testFeeEstimateIncludesMaximumNominationPayload() throws {
        let f = StakingAmountStateFixture()
        f.state.didReceive(maxNominations: 16)
        let builder = try f.build()
        XCTAssertEqual(builder.calls, ["bond", "nominate"])
        XCTAssertEqual(f.calls.nominations.last?.count, 16)
        XCTAssertTrue(f.calls.nominations.last?.allSatisfy { $0 == f.state.payoutAccount?.toAddress() } == true)
    }

    func testFeeEstimateWithoutAmountDoesNotInventBond() throws {
        let f = StakingAmountStateFixture(amount: nil)
        let builder = try f.build()
        XCTAssertTrue(builder.calls.isEmpty)
        XCTAssertTrue(f.calls.bonds.isEmpty)
    }

    func testFeeEstimateWithoutSigningAccountAddsNoCalls() throws {
        let f = StakingAmountStateFixture(account: nil)
        f.state.didReceive(maxNominations: 16)
        XCTAssertTrue(try f.build().calls.isEmpty)
    }

    func testCallConstructionFailurePropagatesToFeeEstimation() {
        let f = StakingAmountStateFixture()
        f.calls.error = NSError(domain: "amount-call", code: 17)
        XCTAssertThrowsError(try f.build()) { error in
            XCTAssertEqual((error as NSError).domain, "amount-call")
            XCTAssertEqual((error as NSError).code, 17)
        }
    }

    func testBuilderFailurePropagatesWithoutPretendingEstimateSucceeded() {
        let f = StakingAmountStateFixture()
        let builder = SelectConfirmBuilder()
        builder.failure = NSError(domain: "amount-builder", code: 21)
        XCTAssertThrowsError(try f.state.feeExtrinsicBuilderClosure(builder)) { error in
            XCTAssertEqual((error as NSError).domain, "amount-builder")
        }
    }

    func testPayoutSelectionUsesTheSelectedAccountForReviewAndCall() throws {
        let f = StakingAmountStateFixture()
        let selected = try XCTUnwrap(PoolInfoFixture.wallet(Data(repeating: 7, count: 32)).fetch(for: f.asset.chain.accountRequest()))
        f.state.selectPayoutAccount(payoutAccount: selected)
        guard case let .payout(reviewed) = f.state.bonding?.rewardDestination else { return XCTFail("Missing payout review") }
        XCTAssertEqual(reviewed.accountId, selected.accountId)
        _ = try f.build()
        guard case let .payout(address) = f.calls.bonds.last?.reward else { return XCTFail("Missing payout call") }
        XCTAssertEqual(address, selected.toAddress())
        XCTAssertEqual(f.output.updates, 1)
    }

    func testNilPayoutSelectionDoesNotEraseCurrentDestination() {
        let f = StakingAmountStateFixture()
        f.state.selectPayoutDestination()
        let original = f.state.payoutAccount?.accountId
        f.state.selectPayoutAccount(payoutAccount: nil)
        XCTAssertEqual(f.state.payoutAccount?.accountId, original)
        guard case .payout = f.state.rewardDestination else { return XCTFail("Payout was erased") }
        XCTAssertEqual(f.output.updates, 1)
    }

    func testRestakeSelectionReplacesPayoutInTheBuiltCall() throws {
        let f = StakingAmountStateFixture()
        f.state.selectPayoutDestination()
        f.state.selectRestakeDestination()
        _ = try f.build()
        guard case .restake = f.calls.bonds.last?.reward else { return XCTFail("Expected restake call") }
        XCTAssertEqual(f.output.updates, 2)
    }

    func testPayoutWithoutAnAccountCannotInventADestination() {
        let f = StakingAmountStateFixture(account: nil)
        f.state.selectPayoutDestination()
        guard case .restake = f.state.rewardDestination else { return XCTFail("Invented payout account") }
        XCTAssertEqual(f.output.updates, 0)
    }

    func testValidAmountPassesRealMinimumCapacityAndDepositChecks() {
        let f = StakingAmountStateFixture(amount: 10)
        f.ready()
        XCTAssertTrue(f.validators().allSatisfy { $0 == nil })
    }

    func testAmountBelowMinimumBondIsRejected() {
        let f = StakingAmountStateFixture(amount: 4)
        f.ready()
        XCTAssertNotNil(f.validators()[0])
        XCTAssertFalse(f.messages.messages.isEmpty)
    }

    func testFullNominatorCapacityRejectsANewNomination() {
        let f = StakingAmountStateFixture()
        f.ready()
        f.state.didReceive(counterForNominators: 100)
        XCTAssertNotNil(f.validators()[1])
    }

    func testSpendingExistentialDepositIsRejected() {
        let f = StakingAmountStateFixture(amount: 99)
        f.ready()
        XCTAssertNotNil(f.validators()[2])
    }

    func testLocalizationNotifiesTheCurrentPresentationListener() {
        let f = StakingAmountStateFixture()
        f.state.applyLocalization()
        XCTAssertEqual(f.output.updates, 1)
    }

    func testReplacingListenerStopsNotificationsToTheOldScreen() {
        let f = StakingAmountStateFixture()
        let replacement = StakingAmountStateOutput()
        f.state.setStateListener(replacement)
        f.state.didReceive(maxNominations: 16)
        XCTAssertEqual(f.output.updates, 0)
        XCTAssertEqual(replacement.updates, 1)
    }

    func testRealViewModelMirrorsContinueReadinessAndFee() throws {
        let f = StakingAmountStateFixture()
        let initial = try XCTUnwrap(f.factory.buildViewModel(viewModelState: f.state, priceData: nil, calculator: nil))
        XCTAssertFalse(initial.continueAvailable)
        XCTAssertNil(initial.feeViewModel)
        f.ready()
        let ready = try XCTUnwrap(f.factory.buildViewModel(viewModelState: f.state, priceData: nil, calculator: nil))
        XCTAssertTrue(ready.continueAvailable)
        XCTAssertNotNil(ready.feeViewModel)
        XCTAssertNotNil(ready.rewardDestinationViewModel)
    }
}
