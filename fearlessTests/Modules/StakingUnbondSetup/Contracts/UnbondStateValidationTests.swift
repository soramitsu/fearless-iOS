import BigInt
import XCTest
@testable import fearless

@MainActor
final class UnbondStateValidationTests: XCTestCase {
    func testAbsentInputCannotCreateConfirmationOrPassAmountValidation() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            XCTAssertNil(handle.state.confirmationFlow)
            fixture.check(handle.state, at: 0, "error")
        }
    }

    func testEnteredAmountRefreshesAssetAndFeeForEveryFlow() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            handle.state.updateAmount(Decimal(1234) / 100)
            XCTAssertEqual(handle.state.inputAmount, Decimal(1234) / 100)
            XCTAssertEqual(handle.state.amount, Decimal(1234) / 100)
            XCTAssertEqual(fixture.output.events, ["asset", "estimate"])
            XCTAssertNotNil(handle.state.confirmationFlow)
        }
    }

    func testUnknownFeeBlocksAndRequestsAnotherEstimate() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            fixture.check(handle.state, at: 1, "error")
            XCTAssertEqual(fixture.output.events, ["estimate"])
            XCTAssertFalse(fixture.validation.presenter.messages.isEmpty)
        }
    }

    func testFeeUsesAssetPrecisionAndValidZeroReplacesEarlierQuote() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            handle.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            XCTAssertEqual(handle.state.fee, Decimal(250) / 100)
            handle.fee(.success(RuntimeDispatchInfo(feeValue: 0)))
            XCTAssertEqual(handle.state.fee, 0)
            fixture.check(handle.state, at: 1, nil)
            XCTAssertEqual(fixture.output.events, ["fee", "fee"])
        }
    }

    func testFailedFeeRefreshClearsQuoteAndBlocksContinuation() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            handle.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            handle.fee(.failure(fixture.error))
            XCTAssertNil(handle.state.fee, "An earlier quote cannot authorize a failed refresh")
            XCTAssertEqual(fixture.output.errors.last.map { ($0 as NSError).code }, 71)
            fixture.check(handle.state, at: 1, "error")
            XCTAssertEqual(fixture.output.events.filter { $0 == "fee" }.count, 2)
            XCTAssertTrue(fixture.output.events.contains("estimate"))
        }
    }

    func testFrozenBalanceDoesNotPayFeeUsingReservedFunds() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            handle.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            handle.account(.success(fixture.account(free: 1000, frozen: 800)))
            fixture.check(handle.state, at: 2, "error")
            handle.account(.success(fixture.account(free: 1050, frozen: 800)))
            fixture.check(handle.state, at: 2, nil)
        }
    }

    func testAbsentAccountClearsEarlierFeePayingBalance() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            handle.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            handle.account(.success(fixture.account()))
            fixture.check(handle.state, at: 2, nil)
            handle.account(.success(nil))
            fixture.check(handle.state, at: 2, "error")
        }
    }

    func testUnbondCannotExceedCurrentlyBondedAmount() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            handle.state.updateAmount(100)
            fixture.check(handle.state, at: 0, nil)
            handle.state.updateAmount(Decimal(10001) / 100)
            fixture.check(handle.state, at: 0, "error")
        }
    }

    func testBuilderFailurePropagatesWithoutRecordingACompletedCall() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            handle.state.updateAmount(12)
            let builder = SelectConfirmBuilder()
            builder.failure = fixture.error
            XCTAssertThrowsError(try XCTUnwrap(handle.state.builderClosure)(builder)) {
                XCTAssertEqual(($0 as NSError).code, 71)
            }
            XCTAssertTrue(builder.calls.isEmpty)
        }
    }

    func testSuccessfulFeeEstimateRestoresValidationAfterFailure() throws {
        for mode in UnbondStateFixture.Mode.allCases {
            let fixture = UnbondStateFixture()
            let handle = try fixture.handle(mode)
            handle.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            handle.fee(.failure(fixture.error))
            fixture.check(handle.state, at: 1, "error")
            handle.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            XCTAssertEqual(handle.state.fee, Decimal(125) / 100)
            fixture.check(handle.state, at: 1, nil)
        }
    }
}
