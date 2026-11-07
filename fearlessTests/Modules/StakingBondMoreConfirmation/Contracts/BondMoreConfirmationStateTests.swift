import BigInt
import XCTest
@testable import fearless

@MainActor
final class BondMoreConfirmationStateTests: XCTestCase {
    func testRelayBuilderUsesExactBaseUnitsAndMatchingFeeIdentity() throws {
        let f = BondMoreConfirmationFixture(); let state = f.relay(); let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(state.builderClosure)(builder)
        XCTAssertEqual(builder.calls, ["bondExtra"]); XCTAssertEqual(f.calls.amounts, [1234])
        XCTAssertEqual(state.feeReuseIdentifier, "bondExtra"); XCTAssertEqual(f.calls.amounts, [1234, 1234])
    }

    func testPoolBuilderUsesExactBaseUnitsAndMatchingFeeIdentity() throws {
        let f = BondMoreConfirmationFixture(); let state = f.pool(); let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(state.builderClosure)(builder)
        XCTAssertEqual(builder.calls, ["poolBondMore"]); XCTAssertEqual(f.calls.amounts, [1234])
        XCTAssertEqual(state.feeReuseIdentifier, "poolBondMore"); XCTAssertEqual(f.calls.amounts, [1234, 1234])
    }

    func testDelegatorBuilderPreservesReviewedCandidateAndAmount() throws {
        let f = BondMoreConfirmationFixture(); let state = try f.parachain(); let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(state.builderClosure)(builder)
        XCTAssertEqual(builder.calls, ["delegatorBondMore"]); XCTAssertEqual(f.calls.amounts, [1234])
        XCTAssertEqual(f.calls.candidates, [Data(repeating: 7, count: 32)])
        XCTAssertEqual(state.feeReuseIdentifier, "delegatorBondMore")
        XCTAssertEqual(f.calls.candidates, [state.candidate.owner, state.candidate.owner])
    }

    func testCollatorBuilderUsesOwnBondAndNoDelegatorPayload() throws {
        let f = BondMoreConfirmationFixture(); let state = try f.parachain(collator: true); let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(state.builderClosure)(builder)
        XCTAssertEqual(builder.calls, ["candidateBondMore"]); XCTAssertEqual(f.calls.amounts, [1234])
        XCTAssertTrue(f.calls.candidates.isEmpty); XCTAssertEqual(state.feeReuseIdentifier, "candidateBondMore")
    }

    func testBuilderFailurePreservesOriginalErrorForEveryFlow() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode); let builder = SelectConfirmBuilder()
            builder.failure = f.data.error
            XCTAssertThrowsError(try XCTUnwrap(h.state.builderClosure)(builder)) { XCTAssertTrue(($0 as NSError) === f.data.error) }
            XCTAssertTrue(builder.calls.isEmpty)
        }
    }

    func testPoolBuilderCannotSilentlyLoseReviewedCallAfterStateRelease() throws {
        let f = BondMoreConfirmationFixture()
        var state: StakingBondMoreConfirmationPoolViewModelState? = f.pool()
        let closure = try XCTUnwrap(state?.builderClosure); state = nil
        let builder = SelectConfirmBuilder(); _ = try closure(builder)
        XCTAssertEqual(builder.calls, ["poolBondMore"]); XCTAssertEqual(f.calls.amounts, [1234])
    }

    func testParachainBuilderCannotSilentlyLoseReviewedCallAfterStateRelease() throws {
        let f = BondMoreConfirmationFixture()
        var state: StakingBondMoreConfirmationParachainViewModelState? = try f.parachain()
        let closure = try XCTUnwrap(state?.builderClosure); state = nil
        let builder = SelectConfirmBuilder(); _ = try closure(builder)
        XCTAssertEqual(builder.calls, ["delegatorBondMore"])
        XCTAssertEqual(f.calls.candidates, [Data(repeating: 7, count: 32)])
    }

    func testFeeQuotesUseAssetPrecisionIncludingZero() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125))); XCTAssertEqual(h.state.fee, Decimal(125) / 100)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 0))); XCTAssertEqual(h.state.fee, 0)
            XCTAssertEqual(f.output.events, ["fee", "fee"])
        }
    }

    func testUnrepresentableFeeClearsTheOldQuote() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            h.fee(.success(RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024)))
            XCTAssertNil(h.state.fee); XCTAssertEqual(f.output.events, ["fee", "fee"])
        }
    }

    func testFailedFeeRefreshClearsQuoteAndPublishesItsAbsence() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125))); h.fee(.failure(f.data.error))
            XCTAssertNil(h.state.fee); XCTAssertEqual(f.output.events, ["fee", "fee"])
            XCTAssertTrue((f.output.errors.first as NSError?) === f.data.error)
        }
    }

    func testAccountBalanceUsesFreeMinusFrozenAndExcludesReserved() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            h.account(.success(f.data.account(free: 10000, frozen: 8766)))
            XCTAssertEqual(h.state.balance, Decimal(1234) / 100)
            XCTAssertEqual(f.output.events, ["asset", "confirmation"])
        }
    }

    func testRemovedAccountClearsThePreviouslyVisibleBalance() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            h.account(.success(f.data.account())); h.account(.success(nil))
            XCTAssertNil(h.state.balance)
            XCTAssertEqual(f.output.events, ["asset", "confirmation", "asset", "confirmation"])
        }
    }

    func testAccountFailureForwardsExactErrorWithoutInventingNewBalance() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            h.account(.failure(f.data.error))
            XCTAssertNil(h.state.balance); XCTAssertTrue(f.output.events.isEmpty)
            XCTAssertTrue((f.output.errors.first as NSError?) === f.data.error)
        }
    }

    func testMissingQuoteBlocksValidationAndRequestsAnotherEstimate() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[0], "error")
            XCTAssertEqual(f.output.events, ["estimate"])
        }
    }

    func testAmountPlusFeeHasAnExactSpendableBoundary() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            h.account(.success(f.data.account(free: 2000, frozen: 642)))
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[1], "error")
            h.account(.success(f.data.account(free: 2001, frozen: 642)))
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[1], nil)
            h.account(.success(nil))
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[1], "error")
        }
    }

    func testRelayRequiresAnOwnedStashBeforeBonding() {
        let f = BondMoreConfirmationFixture(); let state = f.relay()
        f.data.validation.check(state.validators(using: f.data.validation.locale)[2], "error")
        state.didReceiveStash(result: .success(f.data.validation.account()))
        f.data.validation.check(state.validators(using: f.data.validation.locale)[2], nil)
        state.didReceiveStash(result: .success(nil))
        f.data.validation.check(state.validators(using: f.data.validation.locale)[2], "error")
    }

    func testRelayStashReplacementPublishesReviewAndRefreshesFee() {
        let f = BondMoreConfirmationFixture(); let state = f.relay()
        state.didReceiveStash(result: .success(f.data.validation.account()))
        XCTAssertEqual(state.stashAccount?.accountId, f.data.validation.account().accountId)
        XCTAssertEqual(f.output.events, ["confirmation", "estimate"])
        state.didReceiveStash(result: .failure(f.data.error))
        XCTAssertTrue((f.output.errors.first as NSError?) === f.data.error)
        XCTAssertEqual(f.output.events.count, 2)
    }

    func testRelayStashItemReplacesAndClearsTheReviewedControllerAddress() {
        let f = BondMoreConfirmationFixture(); let state = f.relay()
        state.didReceiveStashItem(result: .success(StashItem(stash: "reviewed-stash", controller: "reviewed-controller")))
        XCTAssertEqual(state.accountAddress, "reviewed-controller")
        state.didReceiveStashItem(result: .success(nil)); XCTAssertNil(state.accountAddress)
        state.didReceiveStashItem(result: .failure(f.data.error))
        XCTAssertTrue((f.output.errors.first as NSError?) === f.data.error)
    }

    func testPoolAndParachainUseTheSelectedWalletAddress() throws {
        let f = BondMoreConfirmationFixture()
        let expected = try XCTUnwrap(f.data.wallet.fetch(for: f.data.asset.chain.accountRequest())?.toAddress())
        XCTAssertEqual(f.pool().accountAddress, expected)
        XCTAssertEqual(try f.parachain().accountAddress, expected)
    }

    func testStatesDoNotRetainTheirPresenterListener() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            var listener: BondMoreConfirmationOutput? = BondMoreConfirmationOutput(); weak var observed = listener
            h.state.setStateListener(listener); listener = nil
            XCTAssertNil(observed); XCTAssertNil(h.state.stateListener)
        }
    }

    func testSubmissionCallbacksPreserveOriginalHashAndError() throws {
        for mode in BondMoreConfirmationFixture.Mode.allCases {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode)
            h.submit(.success("reviewed-bond-more-hash")); h.submit(.failure(f.data.error))
            XCTAssertEqual(try f.output.submissions[0].get(), "reviewed-bond-more-hash")
            XCTAssertThrowsError(try f.output.submissions[1].get()) { XCTAssertTrue(($0 as NSError) === f.data.error) }
        }
    }
}
