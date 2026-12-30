import BigInt
import XCTest
@testable import fearless

@MainActor
final class UnbondConfirmationValidationTests: XCTestCase {
    func testConfirmedAmountCannotExceedCurrentBondedBalance() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let valid = try f.handle(mode, amount: 100)
            let excess = try f.handle(mode, amount: Decimal(10001) / 100)
            f.check(valid.state, 0, nil)
            f.check(excess.state, 0, "error")
        }
    }

    func testMissingFeeBlocksConfirmationAndRequestsEstimate() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            f.check(h.state, 1, "error")
            XCTAssertEqual(f.output.events, ["estimate"])
            XCTAssertFalse(f.data.validation.presenter.messages.isEmpty)
        }
    }

    func testValidFeeUsesPrecisionAndZeroReplacesPreviousQuote() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            XCTAssertEqual(h.state.fee, Decimal(250) / 100)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 0)))
            XCTAssertEqual(h.state.fee, 0)
            f.check(h.state, 1, nil)
            XCTAssertEqual(f.output.events, ["fee", "fee"])
        }
    }

    func testFailedFeeRefreshClearsPreviousQuoteAndBlocksConfirmation() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            h.fee(.failure(f.data.error))
            XCTAssertNil(h.state.fee)
            XCTAssertEqual((f.output.errors.last as NSError?)?.code, 71)
            f.check(h.state, 1, "error")
            XCTAssertEqual(f.output.events.filter { $0 == "fee" }.count, 2)
        }
    }

    func testUnrepresentableFeeCannotKeepAnOlderUsableQuote() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            h.fee(.success(RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024)))
            XCTAssertNil(h.state.fee)
            f.check(h.state, 1, "error")
        }
    }

    func testSuccessfulFeeRefreshRestoresConfirmationAfterFailure() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            h.fee(.failure(f.data.error))
            f.check(h.state, 1, "error")
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            XCTAssertEqual(h.state.fee, Decimal(125) / 100)
            f.check(h.state, 1, nil)
        }
    }

    func testFrozenAndReservedBalancesCannotPayConfirmationFee() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            h.account(.success(f.data.account(free: 1000, frozen: 800)))
            f.check(h.state, 2, "error")
            h.account(.success(f.data.account(free: 1050, frozen: 800)))
            f.check(h.state, 2, nil)
        }
    }

    func testRemovedAccountClearsEarlierSpendableBalance() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            h.account(.success(f.data.account()))
            f.check(h.state, 2, nil)
            h.account(.success(nil))
            f.check(h.state, 2, "error")
        }
    }

    func testAccountReadFailureIsReportedWithoutSubmitting() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            h.account(.failure(f.data.error))
            XCTAssertEqual((f.output.errors.last as NSError?)?.code, 71)
            XCTAssertTrue(f.output.submissions.isEmpty)
        }
    }

    func testBuilderFailureCannotBecomeACompletedCall() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            let builder = SelectConfirmBuilder()
            builder.failure = f.data.error
            XCTAssertThrowsError(try XCTUnwrap(h.state.builderClosure)(builder)) {
                XCTAssertEqual(($0 as NSError).code, 71)
            }
            XCTAssertTrue(builder.calls.isEmpty)
        }
    }

    func testSubmissionCallbackPreservesTransactionHashAndFailure() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            h.submit(.success("synthetic-hash"))
            h.submit(.failure(f.data.error))
            XCTAssertEqual(f.output.submissions.count, 2)
            XCTAssertEqual(try f.output.submissions[0].get(), "synthetic-hash")
            XCTAssertThrowsError(try f.output.submissions[1].get()) { XCTAssertEqual(($0 as NSError).code, 71) }
        }
    }

    func testConfirmationStateDoesNotRetainItsPresenterListener() throws {
        for mode in UnbondConfirmationFixture.Mode.allCases {
            let f = UnbondConfirmationFixture()
            let h = try f.handle(mode)
            var listener: UnbondConfirmationOutput? = UnbondConfirmationOutput()
            weak var weakListener = listener
            h.state.setStateListener(listener)
            listener = nil
            XCTAssertNil(weakListener)
            XCTAssertNil(h.state.stateListener)
        }
    }
}
