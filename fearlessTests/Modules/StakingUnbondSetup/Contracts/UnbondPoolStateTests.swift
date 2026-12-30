import BigInt
import XCTest
@testable import fearless

@MainActor
final class UnbondPoolStateTests: XCTestCase {
    func testMemberPointsExcludeAlreadyUnbondingAmounts() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool()
        fixture.output.events = []
        state.didReceive(stakeInfo: try fixture.member(1234))
        XCTAssertEqual(state.bonded, Decimal(1234) / 100)
        XCTAssertEqual(fixture.output.events, ["asset"])
        state.updateAmount(13)
        fixture.check(state, at: 0, "error")
    }

    func testMissingPoolMembershipClearsBondAndRejectsOldAmount() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool()
        state.updateAmount(25)
        fixture.output.events = []
        state.didReceive(stakeInfo: nil)
        XCTAssertNil(state.bonded)
        XCTAssertTrue(fixture.output.events.contains("asset"))
        fixture.check(state, at: 0, "error")
    }

    func testRootMustKeepTheNetworkMinimumBond() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool(root: true, minimum: 500)
        state.updateAmount(95)
        fixture.check(state, at: 3, nil)
        state.updateAmount(Decimal(9501) / 100)
        fixture.check(state, at: 3, "error")
        XCTAssertFalse(fixture.validation.presenter.messages.isEmpty)
    }

    func testOrdinaryMemberCanExitWithoutDepositorMinimum() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool(root: false, minimum: 500)
        state.updateAmount(100)
        fixture.check(state, at: 0, nil)
        fixture.check(state, at: 3, nil)
    }

    func testUpdatedNetworkMinimumRevalidatesTheRoot() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool(root: true, minimum: 500)
        state.updateAmount(90)
        fixture.check(state, at: 3, nil)
        state.didReceive(networkInfo: fixture.network(1500))
        fixture.check(state, at: 3, "error")
    }

    func testLateNetworkMinimumReplacesAnEarlierUnknownValue() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool(root: true, minimum: nil)
        state.updateAmount(90)
        _ = state.validators(using: fixture.validation.locale)
        state.didReceive(networkInfo: fixture.network(2000))
        fixture.check(state, at: 3, "error")
    }

    func testFeeBuilderUsesOwnedAccountWhileConfirmationKeepsActualAmount() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool()
        state.updateAmount(Decimal(1234) / 100)
        XCTAssertEqual(try fixture.build(state).calls, ["poolUnbond"])
        // The setup builder estimates a maximum-size amount; it never submits.
        XCTAssertEqual(fixture.calls.amounts, [BigUInt(1_000_000_000)])
        XCTAssertEqual(fixture.calls.accounts, [try fixture.accountId()])
        guard case let .pool(amount) = try XCTUnwrap(state.confirmationFlow) else { return XCTFail("Wrong flow") }
        XCTAssertEqual(amount, Decimal(1234) / 100)
    }

    func testPercentageSelectionUpdatesAmountWithoutChangingConstantFeeShape() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool()
        let before = state.reuseIdentifier
        state.selectAmountPercentage(0.5)
        XCTAssertEqual(state.amount, 50)
        XCTAssertEqual(fixture.output.events, ["input", "asset"])
        XCTAssertEqual(state.reuseIdentifier, before)
        guard case let .pool(amount) = try XCTUnwrap(state.confirmationFlow) else { return XCTFail("Wrong flow") }
        XCTAssertEqual(amount, 50)
    }

    func testUpdatedDepositorIdentityChangesRootValidation() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool(root: true, minimum: 500)
        state.updateAmount(100)
        fixture.check(state, at: 3, "error")
        state.didReceive(stakingPool: try fixture.poolInfo(root: false))
        fixture.check(state, at: 3, nil)
        state.didReceive(stakingPool: try fixture.poolInfo(root: true))
        fixture.check(state, at: 3, "error")
    }

    func testMembershipRecoveryRestoresAmountValidation() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool()
        state.updateAmount(20)
        state.didReceive(stakeInfo: nil)
        fixture.check(state, at: 0, "error")
        fixture.output.events = []
        state.didReceive(stakeInfo: try fixture.member(3000))
        XCTAssertEqual(state.bonded, 30)
        fixture.check(state, at: 0, nil)
        XCTAssertEqual(fixture.output.events, ["asset"])
    }

    func testReducedNetworkMinimumAllowsPreviouslyBlockedRootAmount() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.pool(root: true, minimum: 2000)
        state.updateAmount(90)
        fixture.check(state, at: 3, "error")
        state.didReceive(networkInfo: fixture.network(500))
        fixture.check(state, at: 3, nil)
    }
}
