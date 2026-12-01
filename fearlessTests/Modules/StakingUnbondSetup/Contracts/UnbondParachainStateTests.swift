import BigInt
import XCTest
@testable import fearless

@MainActor
final class UnbondParachainStateTests: XCTestCase {
    func testMinimumDelegationUsesOnlyTheSelectedCollator() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.didReceiveTopDelegations(delegations: [
            "other-collator": fixture.top([1]), "selected-collator": fixture.top([700, 500, 900])
        ])
        XCTAssertEqual(state.minimumDelegation, 5)
        state.updateAmount(95)
        XCTAssertFalse(state.isRevoke)
        fixture.check(state, at: 3, nil)
        state.updateAmount(96)
        XCTAssertTrue(state.isRevoke)
        fixture.check(state, at: 3, "warning")
    }

    func testBelowMinimumConfirmsFullRevocationWithOriginalCandidateAndDuration() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.didReceiveTopDelegations(delegations: [state.candidate.address: fixture.top([500])])
        state.didReceiveBondingDuration(result: .success(12))
        state.updateAmount(96)
        XCTAssertEqual(state.inputAmount, 96)
        XCTAssertEqual(state.amount, 100)
        guard case let .parachain(
            candidate,
            delegation,
            amount,
            revoke,
            duration
        ) = try XCTUnwrap(state.confirmationFlow)
        else { return XCTFail("Wrong flow") }
        XCTAssertEqual(candidate.owner, Data(repeating: 7, count: 32))
        XCTAssertEqual(delegation.amount, 10000)
        XCTAssertEqual(amount, 100)
        XCTAssertTrue(revoke)
        XCTAssertEqual(duration, 12)
        XCTAssertEqual(try fixture.build(state).calls, ["revoke"])
        XCTAssertEqual(fixture.calls.accounts, [candidate.owner])
        XCTAssertTrue(fixture.calls.amounts.isEmpty)
    }

    func testExactlyMinimumRemainingKeepsPartialAmount() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.didReceiveTopDelegations(delegations: [state.candidate.address: fixture.top([500])])
        state.updateAmount(95)
        XCTAssertFalse(state.isRevoke)
        XCTAssertEqual(state.amount, 95)
        XCTAssertEqual(try fixture.build(state).calls, ["delegatorLess"])
    }

    func testMissingSelectedCollatorClearsOldMinimumAndRevocationDecision() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.didReceiveTopDelegations(delegations: [state.candidate.address: fixture.top([2000])])
        state.updateAmount(90)
        XCTAssertTrue(state.isRevoke)
        state.didReceiveTopDelegations(delegations: ["other-collator": fixture.top([1])])
        XCTAssertNil(state.minimumDelegation)
        XCTAssertFalse(state.isRevoke)
        XCTAssertEqual(state.amount, 90)
        fixture.check(state, at: 3, "warning")
    }

    func testFullDelegationRevokesEvenWhenMinimumIsZero() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.didReceiveTopDelegations(delegations: [state.candidate.address: fixture.top([0])])
        state.updateAmount(100)
        XCTAssertTrue(state.isRevoke)
        XCTAssertEqual(try fixture.build(state).calls, ["revoke"])
        XCTAssertEqual(fixture.calls.accounts, [Data(repeating: 7, count: 32)])
    }

    func testDelegatorFeeQuoteUsesTargetAndMaximumWhileConfirmationKeepsInput() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.updateAmount(Decimal(1234) / 100)
        XCTAssertEqual(try fixture.build(state).calls, ["delegatorLess"])
        XCTAssertEqual(fixture.calls.accounts, [Data(repeating: 7, count: 32)])
        XCTAssertEqual(fixture.calls.amounts, [BigUInt(1_000_000_000)])
        guard case let .parachain(_, _, amount, revoke, _) = try XCTUnwrap(state.confirmationFlow)
        else { return XCTFail("Wrong flow") }
        XCTAssertEqual(amount, Decimal(1234) / 100)
        XCTAssertFalse(revoke)
    }

    func testOwnedCandidateUsesCandidateBondLessFeeCall() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain(collator: true)
        state.updateAmount(10)
        XCTAssertEqual(try fixture.build(state).calls, ["candidateLess"])
        XCTAssertEqual(fixture.calls.amounts, [BigUInt(1_000_000_000)])
        XCTAssertTrue(fixture.calls.accounts.isEmpty)
    }

    func testPercentageCrossingRevocationBoundaryRequestsNewFee() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.didReceiveTopDelegations(delegations: [state.candidate.address: fixture.top([500])])
        state.updateAmount(10)
        let before = state.reuseIdentifier
        fixture.output.events = []
        state.selectAmountPercentage(1)
        XCTAssertEqual(state.amount, 100)
        XCTAssertTrue(state.isRevoke)
        XCTAssertNotEqual(state.reuseIdentifier, before)
        XCTAssertEqual(Array(fixture.output.events.prefix(2)), ["input", "asset"])
        XCTAssertTrue(fixture.output.events.contains("estimate"), "Percentage input changed the call kind")
    }

    func testNewDelegationThresholdUpdatesDisplayedAmountAndFeeShape() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.didReceiveTopDelegations(delegations: [state.candidate.address: fixture.top([500])])
        state.updateAmount(90)
        XCTAssertEqual(try fixture.build(state).calls, ["delegatorLess"])
        fixture.output.events = []
        state.didReceiveTopDelegations(delegations: [state.candidate.address: fixture.top([1500])])
        XCTAssertEqual(state.amount, 100)
        XCTAssertEqual(try fixture.build(state).calls, ["revoke"])
        XCTAssertTrue(fixture.output.events.contains("asset"), "Revocation replaces the displayed partial amount")
        XCTAssertTrue(fixture.output.events.contains("estimate"))
    }

    func testSetupPublishesAccountAndCollatorBeforeEstimatingFee() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.didSetup()
        XCTAssertEqual(fixture.output.events, ["account", "collator", "estimate"])
        XCTAssertEqual(
            state.accountAddress,
            fixture.wallet.fetch(for: fixture.asset.chain.accountRequest())?.toAddress()
        )
        XCTAssertEqual(state.candidate.address, "selected-collator")
    }

    func testThresholdRemovalRestoresPartialAmountAndRefreshesQuote() throws {
        let fixture = UnbondStateFixture()
        let state = try fixture.parachain()
        state.didReceiveTopDelegations(delegations: [state.candidate.address: fixture.top([2000])])
        state.updateAmount(90)
        XCTAssertTrue(state.isRevoke)
        fixture.output.events = []
        state.didReceiveTopDelegations(delegations: [:])
        XCTAssertFalse(state.isRevoke)
        XCTAssertEqual(state.amount, 90)
        XCTAssertEqual(fixture.output.events, ["asset", "estimate"])
        XCTAssertEqual(try fixture.build(state).calls, ["delegatorLess"])
    }
}
