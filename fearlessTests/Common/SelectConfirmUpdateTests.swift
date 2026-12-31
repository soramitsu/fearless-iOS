import BigInt
import Foundation
import XCTest
@testable import fearless

final class SelectConfirmUpdateTests: XCTestCase {
    func testEveryFlowScalesFeeAndPublishesReplacement() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let fixture = SelectConfirmStateFixture()
            let handle = try fixture.handle(mode)
            XCTAssertNil(handle.state.fee)
            handle.fee(RuntimeDispatchInfo(feeValue: 12345))
            XCTAssertEqual(handle.state.fee, Decimal(12345) / 100)
            handle.fee(RuntimeDispatchInfo(feeValue: 2))
            XCTAssertEqual(handle.state.fee, Decimal(2) / 100)
            XCTAssertEqual(fixture.output.feeCount, 2)
            XCTAssertTrue(fixture.output.errors.isEmpty)
        }
    }

    func testUnrepresentableFeeClearsPreviousQuoteInEveryFlow() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let fixture = SelectConfirmStateFixture()
            let handle = try fixture.handle(mode)
            handle.fee(RuntimeDispatchInfo(feeValue: 50))
            XCTAssertEqual(handle.state.fee, Decimal(1) / 2)
            handle.fee(RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024))
            XCTAssertNil(handle.state.fee)
            XCTAssertEqual(fixture.output.feeCount, 2)
        }
    }

    func testStakingBalanceExcludesFrozenAndReservedFundsInEveryFlow() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let fixture = SelectConfirmStateFixture()
            let handle = try fixture.handle(mode)
            handle.account(.success(fixture.account(free: 12345, frozen: 345)))
            XCTAssertEqual(handle.state.balance, 120)
            handle.account(.success(fixture.account(free: 10, frozen: 11)))
            XCTAssertEqual(handle.state.balance, 0)
        }
    }

    func testMissingAccountClearsPreviousSpendableBalanceInEveryFlow() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let fixture = SelectConfirmStateFixture()
            let handle = try fixture.handle(mode)
            handle.account(.success(fixture.account(free: 400)))
            XCTAssertEqual(handle.state.balance, 4)
            handle.account(.success(nil))
            XCTAssertEqual(handle.state.balance, 0)
            handle.fee(RuntimeDispatchInfo(feeValue: 1))
            try fixture.validation.check(
                XCTUnwrap(handle.state.validators(using: fixture.validation.locale).last),
                "error"
            )
        }
    }

    func testReadFailurePreservesLastBalanceAndSurfacesErrorWithoutInventingSuccess() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let fixture = SelectConfirmStateFixture()
            let handle = try fixture.handle(mode)
            handle.account(.success(fixture.account(free: 400)))
            handle.account(.failure(fixture.error))
            XCTAssertEqual(handle.state.balance, 4)
            XCTAssertEqual(fixture.output.errors.map { ($0 as NSError).code }, [73])
            XCTAssertTrue(fixture.output.events.isEmpty)
        }
    }

    func testFeeFailureIsForwardedWithoutChangingLastQuote() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let fixture = SelectConfirmStateFixture()
            let handle = try fixture.handle(mode)
            handle.fee(RuntimeDispatchInfo(feeValue: 100))
            handle.feeError(fixture.error)
            XCTAssertEqual(handle.state.fee, 1)
            XCTAssertEqual(fixture.output.errors.map { ($0 as NSError).code }, [73])
            XCTAssertEqual(fixture.output.feeCount, 1)
        }
    }

    func testNominationEventsPreserveHashErrorAndOrderInEveryFlow() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let fixture = SelectConfirmStateFixture()
            let handle = try fixture.handle(mode)
            handle.started()
            handle.completed("0xreviewed-transaction")
            handle.failed(fixture.error)
            XCTAssertEqual(fixture.output.events, ["started", "completed:0xreviewed-transaction", "failed"])
            XCTAssertEqual(fixture.output.errors.map { ($0 as NSError).code }, [73])
        }
    }

    func testDetachedListenerReceivesNoLaterCallbacks() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let fixture = SelectConfirmStateFixture()
            let handle = try fixture.handle(mode)
            handle.state.setStateListener(nil)
            handle.account(.failure(fixture.error))
            handle.feeError(fixture.error)
            handle.fee(RuntimeDispatchInfo(feeValue: 1))
            handle.started()
            handle.completed("0xlate")
            handle.failed(fixture.error)
            XCTAssertTrue(fixture.output.events.isEmpty)
            XCTAssertTrue(fixture.output.errors.isEmpty)
            XCTAssertEqual(fixture.output.feeCount, 0)
        }
    }
}
