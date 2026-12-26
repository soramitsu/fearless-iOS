import BigInt
import XCTest
@testable import fearless

@MainActor
final class UnbondRelayStateTests: XCTestCase {
    func testPartialUnbondBuildsTheExactEnteredPlanks() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.updateAmount(Decimal(1234) / 100)
        XCTAssertEqual(try fixture.build(state).calls, ["unbond"])
        XCTAssertEqual(fixture.calls.amounts, [1234])
        guard case let .relaychain(amount) = try XCTUnwrap(state.confirmationFlow) else { return XCTFail("Wrong flow") }
        XCTAssertEqual(amount, Decimal(1234) / 100)
    }

    func testNominatorBelowMinimumChillsBeforeUnbonding() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.didReceiveNomination(result: .success(try fixture.nomination()))
        state.updateAmount(91)
        XCTAssertEqual(try fixture.build(state).calls, ["chill", "unbond"])
        XCTAssertEqual(fixture.calls.amounts, [9100])
        XCTAssertTrue(fixture.calls.payees.isEmpty)
    }

    func testRemainingBondExactlyAtMinimumDoesNotChill() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.didReceiveNomination(result: .success(try fixture.nomination()))
        state.updateAmount(90)
        XCTAssertEqual(try fixture.build(state).calls, ["unbond"])
    }

    func testFullNominatorExitOrdersChillUnbondThenStashPayee() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.didReceiveNomination(result: .success(try fixture.nomination()))
        state.didReceivePayee(result: .success(.staked))
        state.updateAmount(100)
        XCTAssertEqual(try fixture.build(state).calls, ["chill", "unbond", "setPayee"])
        XCTAssertEqual(fixture.calls.amounts, [10000])
        XCTAssertEqual(fixture.calls.payees, [.stash])
        fixture.check(state, at: 4, "warning")
    }

    func testMissingNominationDoesNotInventChillForAFullExit() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.didReceiveNomination(result: .success(nil))
        state.updateAmount(100)
        XCTAssertEqual(try fixture.build(state).calls, ["unbond"])
    }

    func testSeparateRewardAccountIsNotResetDuringExit() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.didReceivePayee(result: .success(.account(Data(repeating: 8, count: 32))))
        state.updateAmount(100)
        XCTAssertEqual(try fixture.build(state).calls, ["unbond"])
        XCTAssertTrue(fixture.calls.payees.isEmpty)
    }

    func testPercentageSelectionPublishesInputBeforeAssetAndQuote() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.selectAmountPercentage(0.25)
        XCTAssertEqual(state.amount, 25)
        XCTAssertEqual(fixture.output.events, ["input", "asset", "estimate"])
        XCTAssertEqual(try fixture.build(state).calls, ["unbond"])
        XCTAssertEqual(fixture.calls.amounts, [2500])
    }

    func testMissingControllerRefreshRevokesEarlierControllerValidation() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        fixture.check(state, at: 3, nil)
        state.didReceiveController(result: .success(nil))
        XCTAssertNil(state.controller)
        fixture.check(state, at: 3, "error")
    }

    func testMissingLedgerClearsBondAndBlocksUsingOldAmount() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.updateAmount(20)
        fixture.output.events = []
        state.didReceiveStakingLedger(result: .success(nil))
        XCTAssertNil(state.bonded)
        XCTAssertEqual(fixture.output.events.first, "asset")
        fixture.check(state, at: 0, "error")
        state.selectAmountPercentage(0.5)
        XCTAssertEqual(state.inputAmount, 20)
    }

    func testLedgerChangeThatAddsChillRequestsANewFee() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.didReceiveNomination(result: .success(try fixture.nomination()))
        state.updateAmount(80)
        XCTAssertEqual(try fixture.build(state).calls, ["unbond"])
        fixture.output.events = []
        state.didReceiveStakingLedger(result: .success(try fixture.ledger(8500)))
        XCTAssertEqual(try fixture.build(state).calls, ["chill", "unbond"])
        XCTAssertTrue(fixture.output.events.contains("estimate"), "Changed extrinsic needs a fresh fee")
    }

    func testDepositChangeThatAddsPayeeResetRequestsANewFee() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.didReceivePayee(result: .success(.staked))
        state.updateAmount(95)
        XCTAssertEqual(try fixture.build(state).calls, ["unbond"])
        fixture.output.events = []
        state.didReceiveExistentialDeposit(result: .success(600))
        XCTAssertEqual(try fixture.build(state).calls, ["unbond", "setPayee"])
        XCTAssertTrue(fixture.output.events.contains("estimate"))
    }

    func testNominationRemovalChangesReuseKeyAndRefreshesFee() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.didReceiveNomination(result: .success(try fixture.nomination()))
        state.updateAmount(95)
        let before = state.reuseIdentifier
        fixture.output.events = []
        state.didReceiveNomination(result: .success(nil))
        XCTAssertNotEqual(state.reuseIdentifier, before)
        XCTAssertEqual(fixture.output.events, ["estimate"])
        XCTAssertEqual(try fixture.build(state).calls, ["unbond"])
    }

    func testRetainedRelayBuilderFailsSafelyAfterStateRelease() throws {
        let fixture = UnbondStateFixture()
        var state: StakingUnbondSetupRelaychainViewModelState? = try fixture.relay()
        weak var released = state
        let closure = try XCTUnwrap(state?.builderClosure)
        state = nil
        XCTAssertNil(released)
        let builder = SelectConfirmBuilder()
        XCTAssertThrowsError(try closure(builder))
        XCTAssertTrue(builder.calls.isEmpty)
    }

    func testLedgerRecoveryRestoresBondAndRefreshesQuote() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.relay()
        state.updateAmount(20)
        state.didReceiveStakingLedger(result: .success(nil))
        fixture.check(state, at: 0, "error")
        fixture.output.events = []
        state.didReceiveStakingLedger(result: .success(try fixture.ledger(5000)))
        XCTAssertEqual(state.bonded, 50)
        fixture.check(state, at: 0, nil)
        XCTAssertEqual(fixture.output.events, ["asset", "estimate"])
    }
}
