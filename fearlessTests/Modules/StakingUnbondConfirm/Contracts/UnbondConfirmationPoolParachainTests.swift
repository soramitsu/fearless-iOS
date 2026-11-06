import XCTest
@testable import fearless

@MainActor
final class UnbondConfirmationPoolParachainTests: XCTestCase {
    func testPoolBuilderUsesExactWalletAccountAndBaseUnitAmount() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.pool(amount: Decimal(1234) / 100)
        XCTAssertEqual(try f.build(state).calls, ["poolUnbond"])
        XCTAssertEqual(f.calls.amounts, [1234])
        XCTAssertEqual(f.calls.accounts, try [f.data.accountId()])
        XCTAssertEqual(state.accountAddress, f.data.wallet.fetch(for: f.data.asset.chain.accountRequest())?.toAddress())
        XCTAssertEqual(state.reuseIdentifier, "poolUnbond")
    }

    func testLegacyPoolBuilderPreservesSameAccountAndAmount() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.pool(amount: Decimal(1234) / 100)
        XCTAssertEqual(try f.build(state, old: true).calls, ["poolUnbondOld"])
        XCTAssertEqual(f.calls.amounts, [1234])
        XCTAssertEqual(f.calls.accounts, try [f.data.accountId()])
    }

    func testRemovedPoolMembershipClearsBondAndBlocksConfirmation() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.pool()
        state.didReceive(stakeInfo: nil)
        XCTAssertNil(state.bonded)
        f.check(state, 0, "error")
        XCTAssertEqual(f.output.events, ["asset"])
    }

    func testPoolUpdatesReplaceBondMinimumAndDeposit() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.pool()
        try state.didReceive(stakeInfo: f.data.member(1234))
        state.didReceiveExistentialDeposit(result: .success(200))
        state.didReceiveMinBonded(result: .success(500))
        XCTAssertEqual(state.bonded, Decimal(1234) / 100)
        XCTAssertEqual(state.minimalBalance, 2)
        XCTAssertEqual(state.minNominatorBonded, 5)
        state.didReceiveMinBonded(result: .success(nil))
        XCTAssertNil(state.minNominatorBonded)
        XCTAssertEqual(f.output.events, ["asset", "asset", "estimate", "estimate", "estimate"])
    }

    func testPoolErrorsForwardAndFeeFailureRequestsFallback() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.pool()
        state.didReceive(error: f.data.error)
        state.didReceiveExistentialDeposit(result: .failure(f.data.error))
        state.didReceiveMinBonded(result: .failure(f.data.error))
        state.didReceiveFee(result: .failure(f.data.error))
        XCTAssertEqual(f.output.errors.map { ($0 as NSError).code }, [71, 71, 71, 71])
        XCTAssertEqual(f.output.events.filter { $0 == "fee-error" }.count, 1)
        XCTAssertTrue(f.output.submissions.isEmpty)
    }

    func testDelegatorReductionKeepsSelectedCandidateAndExactAmount() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.parachain(amount: Decimal(1234) / 100)
        XCTAssertEqual(try f.build(state).calls, ["delegatorLess"])
        XCTAssertEqual(f.calls.amounts, [1234])
        XCTAssertEqual(f.calls.accounts, [Data(repeating: 7, count: 32)])
        XCTAssertEqual(state.bonded, 100)
        XCTAssertEqual(state.reuseIdentifier, "delegatorLess")
        XCTAssertNil(state.builderClosureOld)
    }

    func testCollatorReductionUsesCandidateBondLessWithoutDelegatorCall() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.parachain(amount: 12, collator: true)
        XCTAssertEqual(try f.build(state).calls, ["candidateLess"])
        XCTAssertEqual(f.calls.amounts, [1200])
        XCTAssertTrue(f.calls.accounts.isEmpty)
        XCTAssertEqual(state.reuseIdentifier, "candidateLess")
    }

    func testRevokeUsesSelectedCandidateWithoutInventingReductionAmount() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.parachain(revoke: true)
        XCTAssertEqual(try f.build(state).calls, ["revoke"])
        XCTAssertEqual(f.calls.accounts, [Data(repeating: 7, count: 32)])
        XCTAssertTrue(f.calls.amounts.isEmpty)
        XCTAssertEqual(state.reuseIdentifier, "revoke")
    }

    func testParachainLimitsAndAccountAddressFollowCurrentWallet() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.parachain()
        state.didReceiveExistentialDeposit(result: .success(123))
        state.didReceiveMinBonded(result: .success(456))
        XCTAssertEqual(state.minimalBalance, Decimal(123) / 100)
        XCTAssertEqual(state.minNominatorBonded, Decimal(456) / 100)
        state.didReceiveMinBonded(result: .success(nil))
        XCTAssertNil(state.minNominatorBonded)
        XCTAssertEqual(state.accountAddress, f.data.wallet.fetch(for: f.data.asset.chain.accountRequest())?.toAddress())
        XCTAssertEqual(f.output.events, ["asset", "estimate", "estimate", "estimate"])
    }

    func testParachainLimitFailuresReachListenerWithoutSubmission() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.parachain()
        state.didReceiveExistentialDeposit(result: .failure(f.data.error))
        state.didReceiveMinBonded(result: .failure(f.data.error))
        XCTAssertEqual(f.output.errors.map { ($0 as NSError).code }, [71, 71])
        XCTAssertTrue(f.output.submissions.isEmpty)
    }
}
