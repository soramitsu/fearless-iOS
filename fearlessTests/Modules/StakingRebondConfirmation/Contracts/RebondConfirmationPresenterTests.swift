import BigInt
import XCTest
@testable import fearless

@MainActor
final class RebondConfirmationPresenterTests: XCTestCase {
    func testSetupRendersActualRelayStateAndEstimatesWithoutSubmitting() throws {
        let f = try RebondConfirmationPresentationFixture()
        XCTAssertTrue(f.state.stateListener === f.presenter)
        XCTAssertEqual(f.input.setups, 1); XCTAssertEqual(f.input.fees.count, 1)
        XCTAssertEqual(f.input.fees.first?.identity, "rebond")
        XCTAssertEqual(f.view.confirmations.count, 1); XCTAssertEqual(f.view.assets.first?.symbol, "TST")
        XCTAssertEqual(f.view.fees.count, 1); XCTAssertNil(f.view.fees[0])
        XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testMissingFeeBlocksSubmitAndRequestsAnotherQuote() throws {
        let f = try RebondConfirmationPresentationFixture(); f.presenter.confirm()
        XCTAssertTrue(f.input.submissions.isEmpty); XCTAssertEqual(f.view.starts, 0); XCTAssertEqual(f.input.fees.count, 2)
    }

    func testInsufficientSpendableBalanceBlocksSubmit() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready()
        f.state.didReceiveAccountInfo(result: .success(f.data.data.account(free: 124)))
        f.presenter.confirm(); XCTAssertTrue(f.input.submissions.isEmpty); XCTAssertEqual(f.view.starts, 0)
    }

    func testReadySubmitUsesExactReviewedRebondAmount() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready()
        f.data.calls.accounts = []; f.data.calls.amounts = []
        f.presenter.confirm(); XCTAssertEqual(f.input.submissions.count, 1); XCTAssertEqual(f.view.starts, 1)
        XCTAssertTrue(f.data.calls.accounts.isEmpty)
        let builder = SelectConfirmBuilder(); _ = try XCTUnwrap(f.input.submissions[0])(builder)
        XCTAssertEqual(builder.calls, ["rebond"])
        XCTAssertEqual(try XCTUnwrap(builder.arguments.first as? BigUInt), 700)
    }

    func testRepeatedConfirmWhilePendingCannotSubmitTwice() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready()
        f.presenter.confirm(); f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1); XCTAssertEqual(f.view.starts, 1)
    }

    func testFailureStopsLoadingAndAllowsExplicitRetry() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready(); f.presenter.confirm()
        f.presenter.didSubmitRebonding(result: .failure(f.data.data.error))
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(f.router.failures, 1); XCTAssertTrue(f.router.completedViews.isEmpty)
        f.presenter.confirm(); XCTAssertEqual(f.input.submissions.count, 2)
    }

    func testSuccessCompletesExactMountedViewAndStopsLoading() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready(); f.presenter.confirm()
        f.presenter.didSubmitRebonding(result: .success("synthetic-hash"))
        XCTAssertEqual(f.view.stops, 1); XCTAssertEqual(f.router.completedViews.count, 1)
        XCTAssertTrue(f.router.completedViews[0] === f.view); XCTAssertEqual(f.router.failures, 0)
    }

    func testDuplicateSuccessCannotCompleteSameReviewTwice() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready(); f.presenter.confirm()
        f.presenter.didSubmitRebonding(result: .success("synthetic-hash")); f.presenter.didSubmitRebonding(result: .success("synthetic-hash"))
        XCTAssertEqual(f.router.completedViews.count, 1); XCTAssertEqual(f.view.stops, 1)
    }

    func testCompletedReviewCannotSubmitAgain() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready(); f.presenter.confirm()
        f.presenter.didSubmitRebonding(result: .success("synthetic-hash")); f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1); XCTAssertEqual(f.view.starts, 1)
    }

    func testUnsolicitedCompletionCannotNavigate() throws {
        let f = try RebondConfirmationPresentationFixture()
        f.presenter.didSubmitRebonding(result: .success("unsolicited"))
        XCTAssertTrue(f.router.completedViews.isEmpty); XCTAssertEqual(f.view.stops, 0)
    }

    func testDetachedViewCannotStartInvisibleSubmission() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready(); f.presenter.view = nil
        f.presenter.confirm(); XCTAssertTrue(f.input.submissions.isEmpty)
    }

    func testFailedQuoteRefreshClearsVisibleFee() throws {
        let f = try RebondConfirmationPresentationFixture(); f.ready()
        XCTAssertTrue(try XCTUnwrap(f.view.fees.last.flatMap { $0 }).amount.contains("1.25"))
        f.state.didReceiveFee(result: .failure(f.data.data.error))
        XCTAssertNil(f.view.fees.last.flatMap { $0 })
    }

    func testPresenterReleaseDoesNotLeaveAStateOwnershipCycle() throws {
        var f: RebondConfirmationPresentationFixture? = try RebondConfirmationPresentationFixture()
        weak var presenter = f?.presenter; let state = f?.state
        f = nil; XCTAssertNil(presenter); XCTAssertNil(state?.stateListener)
    }

    func testPendingCompletionCannotNavigateThroughReplacementView() throws {
        let f = try RebondConfirmationPresentationFixture()
        f.ready(); f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1)
        let replacement = RebondConfirmationPresentationView()
        f.presenter.view = replacement
        f.presenter.didSubmitRebonding(result: .success("synthetic-original-review-hash"))
        XCTAssertEqual(replacement.starts, 0); XCTAssertEqual(replacement.stops, 0)
        XCTAssertTrue(f.router.completedViews.isEmpty); XCTAssertEqual(f.router.failures, 0)
    }
}
