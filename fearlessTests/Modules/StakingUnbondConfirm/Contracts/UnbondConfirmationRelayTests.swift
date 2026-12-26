import XCTest
@testable import fearless

@MainActor
final class UnbondConfirmationRelayTests: XCTestCase {
    func testPartialUnbondUsesExactBaseUnitAmountWithoutExtraCalls() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay(amount: Decimal(1234) / 100)
        XCTAssertEqual(try f.build(state).calls, ["unbond"])
        XCTAssertEqual(f.calls.amounts, [1234])
        XCTAssertNil(state.builderClosureOld)
        XCTAssertEqual(state.accountAddress, "synthetic-controller")
    }

    func testNominatorBelowMinimumChillsBeforeUnbond() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay(amount: 91)
        try state.didReceiveNomination(result: .success(f.data.nomination()))
        XCTAssertEqual(try f.build(state).calls, ["chill", "unbond"])
        XCTAssertEqual(f.calls.amounts, [9100])
    }

    func testRemainingBondAtMinimumDoesNotChill() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay(amount: 90)
        try state.didReceiveNomination(result: .success(f.data.nomination()))
        XCTAssertEqual(try f.build(state).calls, ["unbond"])
    }

    func testFullUnbondChillsThenResetsCompoundingRewardsToStash() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay(amount: 100)
        try state.didReceiveNomination(result: .success(f.data.nomination()))
        state.didReceivePayee(result: .success(.staked))
        XCTAssertTrue(state.shouldResetRewardDestination)
        XCTAssertEqual(try f.build(state).calls, ["chill", "unbond", "setPayee"])
        XCTAssertEqual(f.calls.payees, [.stash])
    }

    func testCompoundingDestinationResetsOnlyBelowExistentialDeposit() throws {
        let f = UnbondConfirmationFixture()
        let below = try f.relay(amount: 99)
        below.didReceivePayee(result: .success(.staked))
        XCTAssertEqual(try f.build(below).calls, ["unbond", "setPayee"])
        let equal = try f.relay(amount: 98)
        equal.didReceivePayee(result: .success(.staked))
        XCTAssertFalse(equal.shouldResetRewardDestination)
        XCTAssertEqual(try f.build(equal).calls, ["unbond"])
    }

    func testNoncompoundingPayeeNeedsNoResetEvenForFullUnbond() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay(amount: 100)
        state.didReceivePayee(result: .success(.stash))
        XCTAssertFalse(state.shouldResetRewardDestination)
        XCTAssertEqual(try f.build(state).calls, ["unbond"])
    }

    func testRemovedNominationRemovesChillFromNextBuilder() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay(amount: 91)
        try state.didReceiveNomination(result: .success(f.data.nomination()))
        XCTAssertEqual(try f.build(state).calls, ["chill", "unbond"])
        state.didReceiveNomination(result: .success(nil))
        XCTAssertEqual(try f.build(state).calls, ["unbond"])
    }

    func testChangedChillRequirementInvalidatesFeeReuseIdentity() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay(amount: 91)
        let before = try XCTUnwrap(state.reuseIdentifier)
        try state.didReceiveNomination(result: .success(f.data.nomination()))
        XCTAssertEqual(try f.build(state).calls, ["chill", "unbond"])
        XCTAssertNotEqual(state.reuseIdentifier, before)
    }

    func testChangedRewardResetRequirementInvalidatesFeeReuseIdentity() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay(amount: 99)
        let before = try XCTUnwrap(state.reuseIdentifier)
        state.didReceivePayee(result: .success(.staked))
        XCTAssertNotEqual(state.reuseIdentifier, before)
    }

    func testRemovedStakingLedgerClearsBondAndBlocksAmount() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay()
        state.didReceiveStakingLedger(result: .success(nil))
        XCTAssertNil(state.bonded)
        f.check(state, 0, "error")
        XCTAssertEqual(f.output.events, ["asset", "estimate"])
    }

    func testRemovedControllerCannotKeepPreviouslyAvailableSigningAccount() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay()
        XCTAssertNotNil(state.controller)
        state.didReceiveController(result: .success(nil))
        XCTAssertNil(state.controller)
        f.check(state, 3, "error")
        XCTAssertEqual(f.output.events, ["confirmation", "estimate"])
    }

    func testRemovedStashClearsDisplayedControllerAddress() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay()
        state.didReceiveStashItem(result: .success(nil))
        XCTAssertNil(state.accountAddress)
    }

    func testLedgerDepositAndMinimumUpdatesUseAssetPrecision() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay()
        try state.didReceiveStakingLedger(result: .success(f.data.ledger(4567)))
        state.didReceiveExistentialDeposit(result: .success(123))
        state.didReceiveMinBonded(result: .success(987))
        XCTAssertEqual(state.bonded, Decimal(4567) / 100)
        XCTAssertEqual(state.minimalBalance, Decimal(123) / 100)
        XCTAssertEqual(state.minNominatorBonded, Decimal(987) / 100)
        state.didReceiveMinBonded(result: .success(nil))
        XCTAssertEqual(state.minNominatorBonded, 0)
        XCTAssertEqual(f.output.events, ["asset", "estimate", "asset", "estimate", "estimate", "estimate"])
    }

    func testEachRelaySubscriptionErrorReachesListenerWithoutSubmission() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.relay()
        state.didReceiveStakingLedger(result: .failure(f.data.error))
        state.didReceiveExistentialDeposit(result: .failure(f.data.error))
        state.didReceiveController(result: .failure(f.data.error))
        state.didReceiveStashItem(result: .failure(f.data.error))
        state.didReceivePayee(result: .failure(f.data.error))
        state.didReceiveMinBonded(result: .failure(f.data.error))
        state.didReceiveNomination(result: .failure(f.data.error))
        XCTAssertEqual(f.output.errors.map { ($0 as NSError).code }, Array(repeating: 71, count: 7))
        XCTAssertTrue(f.output.submissions.isEmpty)
    }

    func testRetainedRelayBuilderFailsAfterStateIsReleased() throws {
        let f = UnbondConfirmationFixture()
        var state: StakingUnbondConfirmRelaychainViewModelState? = try f.relay()
        weak var weakState = state
        let closure = try XCTUnwrap(state?.builderClosure)
        state = nil
        XCTAssertNil(weakState)
        let builder = SelectConfirmBuilder()
        XCTAssertThrowsError(try closure(builder))
        XCTAssertTrue(builder.calls.isEmpty)
    }
}
