import BigInt
import XCTest
@testable import fearless

@MainActor
final class RebondConfirmationStateTests: XCTestCase {
    func testAllIncludesOnlyUnmaturedChunks() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay()
        XCTAssertEqual(state.inputAmount, 7); XCTAssertEqual(state.unbonding, 7)
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 7)))
        XCTAssertEqual(state.inputAmount, 4); XCTAssertEqual(state.unbonding, 4)
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 10)))
        XCTAssertEqual(state.inputAmount, 0); XCTAssertEqual(state.unbonding, 0)
    }

    func testLastSelectsLastUnmaturedChunkAndClearsAtMaturity() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay(.last)
        XCTAssertEqual(state.inputAmount, 4)
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 10)))
        XCTAssertNil(state.inputAmount); XCTAssertNil(state.builderClosure)
    }

    func testAllAndLastWaitForBothLedgerAndEra() throws {
        let f = RebondConfirmationFixture()
        for variant in [SelectedRebondVariant.all, .last] {
            let state = try f.relay(variant, ready: false)
            XCTAssertNil(state.inputAmount); XCTAssertNil(state.reuseIdentifier)
            try state.didReceiveStakingLedger(result: .success(f.ledger()))
            XCTAssertNil(state.inputAmount)
            state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 5)))
            XCTAssertNotNil(state.inputAmount)
            state.didReceiveStakingLedger(result: .success(nil))
            XCTAssertNil(state.inputAmount); XCTAssertNil(state.builderClosure)
        }
    }

    func testCustomAmountBuildsExactBaseUnitsWithoutRoundingUp() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay(.custom(amount: Decimal(125) / 100))
        XCTAssertEqual(state.inputAmount, Decimal(125) / 100)
        XCTAssertEqual(try f.build(state).calls, ["rebond"])
        XCTAssertEqual(f.calls.amounts, [125]); XCTAssertEqual(state.reuseIdentifier, "rebond")
    }

    func testAllBuilderTracksChangedEraAmount() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay()
        _ = try f.build(state); XCTAssertEqual(f.calls.amounts, [700])
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 7)))
        _ = try f.build(state); XCTAssertEqual(f.calls.amounts, [400])
    }

    func testCustomAmountAboveAvailableUnbondingIsRejected() throws {
        let f = RebondConfirmationFixture()
        for (amount, error) in [(Decimal(7), String?.none), (Decimal(701) / 100, "error")] {
            let state = try f.relay(.custom(amount: amount))
            f.data.validation.check(state.dataValidators(locale: f.data.validation.locale)[0], error)
        }
    }

    func testParachainRevokeAndDecreaseAmountsUseAssetPrecision() throws {
        let f = RebondConfirmationFixture()
        for revoke in [false, true] {
            let state = try f.parachain(revoke: revoke)
            XCTAssertEqual(state.inputAmount, Decimal(1234) / 100)
        }
    }

    func testDelegatorCancellationUsesExactSelectedCollator() throws {
        let f = RebondConfirmationFixture(); let state = try f.parachain()
        XCTAssertEqual(try f.build(state).calls, ["cancelDelegation"])
        XCTAssertEqual(f.calls.accounts, [Data(repeating: 7, count: 32)])
        XCTAssertEqual(state.reuseIdentifier, "cancelDelegation")
    }

    func testCollatorCancellationUsesCandidateCallWithoutDelegatorPayload() throws {
        let f = RebondConfirmationFixture(); let state = try f.parachain(collator: true)
        XCTAssertEqual(try f.build(state).calls, ["cancelCandidate"])
        XCTAssertTrue(f.calls.accounts.isEmpty); XCTAssertEqual(state.reuseIdentifier, "cancelCandidate")
    }

    func testBuilderFailuresPreserveOriginalError() throws {
        for mode in RebondConfirmationFixture.Mode.allCases {
            let f = RebondConfirmationFixture(); let h = try f.handle(mode)
            let builder = SelectConfirmBuilder(); builder.failure = f.data.error
            XCTAssertThrowsError(try XCTUnwrap(h.state.builderClosure)(builder)) { XCTAssertEqual(($0 as NSError).code, 71) }
            XCTAssertTrue(builder.calls.isEmpty)
        }
    }

    func testFeePrecisionAndZeroReplaceOldQuote() throws {
        for mode in RebondConfirmationFixture.Mode.allCases {
            let f = RebondConfirmationFixture(); let h = try f.handle(mode)
            h.receiveFee(.success(RuntimeDispatchInfo(feeValue: 125)))
            XCTAssertEqual(h.fee(), Decimal(125) / 100)
            h.receiveFee(.success(RuntimeDispatchInfo(feeValue: 0)))
            XCTAssertEqual(h.fee(), 0); XCTAssertEqual(f.output.events, ["fee", "fee"])
        }
    }

    func testFailedFeeRefreshClearsOldQuoteAndVisibleFee() throws {
        for mode in RebondConfirmationFixture.Mode.allCases {
            let f = RebondConfirmationFixture(); let h = try f.handle(mode)
            h.receiveFee(.success(RuntimeDispatchInfo(feeValue: 125)))
            h.receiveFee(.failure(f.data.error))
            XCTAssertNil(h.fee()); XCTAssertEqual(f.output.events, ["fee", "fee"])
        }
    }

    func testUnrepresentableFeeClearsOldQuote() throws {
        for mode in RebondConfirmationFixture.Mode.allCases {
            let f = RebondConfirmationFixture(); let h = try f.handle(mode)
            h.receiveFee(.success(RuntimeDispatchInfo(feeValue: 125)))
            h.receiveFee(.success(RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024)))
            XCTAssertNil(h.fee())
        }
    }

    func testSpendableBalanceExcludesReservedAndFrozenFundsAndClearsOnRemoval() throws {
        for mode in RebondConfirmationFixture.Mode.allCases {
            let f = RebondConfirmationFixture(); let h = try f.handle(mode)
            h.receiveAccount(.success(f.data.account(free: 1000, frozen: 800)))
            XCTAssertEqual(h.balance(), 2)
            h.receiveAccount(.success(nil)); XCTAssertNil(h.balance())
        }
    }

    func testMissingRelayFeeRejectsAndRequestsNewEstimate() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay()
        f.data.validation.check(state.dataValidators(locale: f.data.validation.locale)[1], "error")
        XCTAssertEqual(f.output.events, ["estimate"])
    }

    func testRelayRequiresSpendableFeeAndCurrentController() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay()
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 250)))
        state.didReceiveAccountInfo(result: .success(f.data.account(free: 1000, frozen: 800)))
        f.data.validation.check(state.dataValidators(locale: f.data.validation.locale)[2], "error")
        state.didReceiveAccountInfo(result: .success(f.data.account(free: 1050, frozen: 800)))
        f.data.validation.check(state.dataValidators(locale: f.data.validation.locale)[2], nil)
        state.didReceiveController(result: .success(nil))
        XCTAssertNil(state.controller)
        f.data.validation.check(state.dataValidators(locale: f.data.validation.locale)[3], "error")
    }

    func testParachainMissingFeeCannotPassConfirmationValidation() throws {
        let f = RebondConfirmationFixture(); let state = try f.parachain()
        let validators = state.dataValidators(locale: f.data.validation.locale)
        XCTAssertFalse(validators.isEmpty, "Cancellation still requires an available transaction fee")
        var accepted = false
        DataValidationRunner(validators: validators).runValidation { accepted = true }
        XCTAssertFalse(accepted)
    }

    func testStatesDoNotRetainPresenterListener() throws {
        for mode in RebondConfirmationFixture.Mode.allCases {
            let f = RebondConfirmationFixture(); let h = try f.handle(mode)
            var output: RebondConfirmationOutput? = RebondConfirmationOutput()
            weak var observed = output
            h.state.setStateListener(output); output = nil
            XCTAssertNil(observed); XCTAssertNil(h.state.stateListener)
        }
    }

    func testRelaySubscriptionChangesRefreshAffectedModelsAndFee() throws {
        let f = RebondConfirmationFixture(); let state = try f.relay()
        try state.didReceiveStakingLedger(result: .success(f.ledger()))
        XCTAssertEqual(f.output.events, ["confirmation", "asset", "estimate"])
        f.output.events = []
        state.didReceiveController(result: .success(f.data.validation.account()))
        XCTAssertEqual(f.output.events, ["confirmation", "estimate"])
        f.output.events = []
        state.didReceiveActiveEra(result: .success(nil))
        XCTAssertNil(state.activeEra); XCTAssertNil(state.inputAmount)
        XCTAssertEqual(f.output.events, ["asset", "confirmation"])
        state.didReceiveStashItem(result: .success(nil)); XCTAssertNil(state.selectableAccountAddress)
    }

    func testSubmissionResultsPreserveTransactionHashAndOriginalError() throws {
        for mode in RebondConfirmationFixture.Mode.allCases {
            let f = RebondConfirmationFixture(); let h = try f.handle(mode)
            h.submit(.success("synthetic-rebond-hash")); h.submit(.failure(f.data.error))
            XCTAssertEqual(try f.output.submissions[0].get(), "synthetic-rebond-hash")
            XCTAssertThrowsError(try f.output.submissions[1].get()) { XCTAssertEqual(($0 as NSError).code, 71) }
        }
    }

    func testParachainRequiresSpendableFeeAndAcceptsExactBoundary() throws {
        let f = RebondConfirmationFixture(); let state = try f.parachain()
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 250)))
        for (free, expected) in [(1000, false), (1050, true)] {
            state.didReceiveAccountInfo(result: .success(f.data.account(free: BigUInt(free), frozen: 800)))
            var accepted = false
            DataValidationRunner(validators: state.dataValidators(locale: f.data.validation.locale)).runValidation { accepted = true }
            XCTAssertEqual(accepted, expected)
        }
        state.didReceiveAccountInfo(result: .success(nil))
        var accepted = false
        DataValidationRunner(validators: state.dataValidators(locale: f.data.validation.locale)).runValidation { accepted = true }
        XCTAssertFalse(accepted, "Removed account balance cannot authorize a fee")
    }

    func testParachainFailedQuoteRequestsRefreshAndFreshQuoteRestoresValidation() throws {
        let f = RebondConfirmationFixture(); let state = try f.parachain()
        state.didReceiveAccountInfo(result: .success(f.data.account(free: 1000)))
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125)))
        state.didReceiveFee(result: .failure(f.data.error))
        var accepted = false
        DataValidationRunner(validators: state.dataValidators(locale: f.data.validation.locale)).runValidation { accepted = true }
        XCTAssertFalse(accepted); XCTAssertEqual(f.output.events, ["fee", "fee", "estimate"])
        state.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 125)))
        DataValidationRunner(validators: state.dataValidators(locale: f.data.validation.locale)).runValidation { accepted = true }
        XCTAssertTrue(accepted); XCTAssertEqual(f.output.events, ["fee", "fee", "estimate", "fee"])
    }
}
