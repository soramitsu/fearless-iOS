import BigInt
import XCTest
@testable import fearless

@MainActor
final class PayoutConfirmationStateTests: XCTestCase {
    func testPoolBuilderSelectsClaimRewardsWithoutUnrelatedPayload() throws {
        let f = PayoutConfirmationFixture(); let state = f.pool(); let builder = SelectConfirmBuilder()
        XCTAssertTrue(try XCTUnwrap(state.builderClosure)(builder) === builder)
        XCTAssertEqual(builder.calls, ["claimPoolRewards"])
    }

    func testPoolBuilderPreservesOriginalConstructionError() throws {
        let f = PayoutConfirmationFixture(); let builder = SelectConfirmBuilder(); builder.failure = f.data.error
        XCTAssertThrowsError(try XCTUnwrap(f.pool().builderClosure)(builder)) { XCTAssertTrue(($0 as NSError) === f.data.error) }
        XCTAssertTrue(builder.calls.isEmpty)
    }

    func testRelayLeavesBatchBuilderToItsPayoutStrategy() {
        let f = PayoutConfirmationFixture(); XCTAssertNil(f.relay().builderClosure)
    }

    func testRelayFeeRetainsItsAlreadyScaledDecimalPrecision() {
        let f = PayoutConfirmationFixture(); let state = f.relay()
        state.didReceiveFee(result: .success(Decimal(125_001) / 100_000))
        XCTAssertEqual(state.fee, Decimal(125_001) / 100_000)
        state.didReceiveFee(result: .success(0)); XCTAssertEqual(state.fee, 0)
        XCTAssertEqual(f.output.events, ["fee", "fee"])
    }

    func testPoolFeeUsesAssetPrecisionAndClearsUnrepresentableQuotes() {
        let f = PayoutConfirmationFixture(); let state = f.pool()
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125)))
        XCTAssertEqual(state.fee, Decimal(125) / 100)
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 0)))
        XCTAssertEqual(state.fee, 0)
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024)))
        XCTAssertNil(state.fee); XCTAssertEqual(f.output.events, ["fee", "fee", "fee"])
    }

    func testFailedQuoteRefreshClearsFeeAndPublishesItsAbsence() {
        for mode in PayoutConfirmationFixture.Mode.allCases {
            let f = PayoutConfirmationFixture(); let h = f.handle(mode)
            h.quote(); h.failQuote(f.data.error)
            XCTAssertNil(h.state.fee); XCTAssertEqual(f.output.events, ["fee", "fee"])
        }
    }

    func testMissingFeeValidatorRejectsAndNotifiesThePresenter() {
        for mode in PayoutConfirmationFixture.Mode.allCases {
            let f = PayoutConfirmationFixture(); let h = f.handle(mode)
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[0], "error")
            XCTAssertEqual(f.output.events, ["fee"])
        }
    }

    func testRewardAtOrBelowFeeRequiresExplicitWarningAcceptance() {
        for mode in PayoutConfirmationFixture.Mode.allCases {
            let f = PayoutConfirmationFixture(); let h = f.handle(mode); h.quote()
            for (reward, warning) in [(Decimal(1), String?("warning")), (Decimal(125) / 100, "warning"), (Decimal(126) / 100, nil)] {
                h.reward(reward)
                f.data.validation.check(h.state.validators(using: f.data.validation.locale)[1], warning)
            }
        }
    }

    func testSpendableFeeBoundaryExcludesFrozenAndReservedFunds() {
        for mode in PayoutConfirmationFixture.Mode.allCases {
            let f = PayoutConfirmationFixture(); let h = f.handle(mode); h.quote()
            h.account(.success(f.data.account(free: 1000, frozen: 876)))
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[2], "error")
            h.account(.success(f.data.account(free: 1001, frozen: 876)))
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[2], nil)
            h.account(.success(nil))
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[2], "error")
        }
    }

    func testBothStatesPublishExactAccountAndRewardReplacement() {
        let f = PayoutConfirmationFixture(); let relay = f.relay(); let pool = f.pool()
        let account = f.data.validation.account()
        relay.didRecieve(account: account, rewardAmount: Decimal(1250) / 100)
        pool.didRecieve(account: account, rewardAmount: Decimal(375) / 100)
        XCTAssertEqual(relay.account?.accountId, account.accountId); XCTAssertEqual(relay.rewardAmount, Decimal(1250) / 100)
        XCTAssertEqual(pool.account?.accountId, account.accountId); XCTAssertEqual(pool.rewardAmount, Decimal(375) / 100)
        XCTAssertEqual(f.output.events, ["view", "view"])
    }

    func testRelayRewardDestinationRemovalClearsPriorReview() {
        let f = PayoutConfirmationFixture(); let state = f.relay()
        state.didReceiveRewardDestination(result: .success(.restake))
        XCTAssertNotNil(state.rewardDestination)
        state.didReceiveRewardDestination(result: .success(nil))
        XCTAssertNil(state.rewardDestination); XCTAssertEqual(f.output.events, ["view", "view"])
    }

    func testStatesDoNotRetainPresenterListeners() {
        for mode in PayoutConfirmationFixture.Mode.allCases {
            let f = PayoutConfirmationFixture(); let h = f.handle(mode)
            var output: PayoutConfirmationOutput? = PayoutConfirmationOutput(); weak var observed = output
            h.state.setStateListener(output); output = nil
            XCTAssertNil(observed); XCTAssertNil(h.state.stateListener)
        }
    }

    func testStartAndFailureForwardTheExactOriginalError() {
        for mode in PayoutConfirmationFixture.Mode.allCases {
            let f = PayoutConfirmationFixture(); let h = f.handle(mode)
            h.start(); h.fail(f.data.error)
            XCTAssertEqual(f.output.events, ["start"]); XCTAssertTrue((f.output.errors.first as NSError?) === f.data.error)
        }
    }

    func testRelayPreservesAllBatchHashesInOrder() {
        let f = PayoutConfirmationFixture(); f.relay().didCompletePayout(txHashes: ["batch-two", "batch-one"])
        XCTAssertEqual(f.output.hashes, [["batch-two", "batch-one"]])
    }

    func testPoolPreservesBothSubmissionResultBranches() throws {
        let f = PayoutConfirmationFixture(); let state = f.pool()
        state.didCompletePayout(result: .success("pool-claim-hash")); state.didCompletePayout(result: .failure(f.data.error))
        XCTAssertEqual(try f.output.results[0].get(), "pool-claim-hash")
        XCTAssertThrowsError(try f.output.results[1].get()) { XCTAssertTrue(($0 as NSError) === f.data.error) }
    }
}
