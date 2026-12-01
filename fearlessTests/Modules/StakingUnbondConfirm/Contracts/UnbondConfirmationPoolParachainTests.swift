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
}
