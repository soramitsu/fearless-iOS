import BigInt
import XCTest
@testable import fearless

@MainActor
final class CrowdloanConfirmOwnershipTests: XCTestCase {
    func testOldSuccessAfterRetryCannotCompleteCurrentSubmission() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.presenter.confirm()
        let first = try XCTUnwrap(fixture.interactor.submissionIds.first)
        fixture.complete(result: .failure(URLError(.timedOut)))
        fixture.presenter.confirm()
        let second = try XCTUnwrap(fixture.interactor.submissionIds.last)
        XCTAssertNotEqual(first, second)
        fixture.presenter.didSubmitContribution(result: .success("old"), requestId: first)
        XCTAssertEqual(fixture.router.completions, 0)
        XCTAssertEqual(fixture.view.stops, 1)
        fixture.presenter.didSubmitContribution(result: .success("current"), requestId: second)
        XCTAssertEqual(fixture.router.completions, 1)
        XCTAssertEqual(fixture.view.stops, 2)
        XCTAssertEqual(fixture.interactor.submissions, [1234, 1234])
    }

    func testOldFailureAfterRetryCannotUnlockOrShowErrorForCurrentSubmission() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.presenter.confirm()
        let first = try XCTUnwrap(fixture.interactor.submissionIds.first)
        fixture.complete(result: .failure(URLError(.timedOut)))
        fixture.presenter.confirm()
        fixture.presenter.didSubmitContribution(result: .failure(URLError(.cancelled)), requestId: first)
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.router.errors.count, 1)
        XCTAssertEqual(fixture.view.stops, 1)
        XCTAssertEqual(fixture.interactor.submissions, [1234, 1234])
        fixture.complete(result: .success("current"))
        XCTAssertEqual(fixture.router.completions, 1)
    }

    func testRejectedValidationCanBeRequestedAgainWithoutADataUpdate() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready(fee: nil)
        fixture.presenter.confirm(); fixture.presenter.confirm()
        XCTAssertEqual(fixture.interactor.fees, [1234, 1234])
        XCTAssertEqual(fixture.router.validationErrors, ["fee", "fee"])
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.interactor.submissions, [1234])
    }

    func testOldWarningCannotResumeAReplacementValidationAfterBalanceRefresh() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.validator.holdsValidation = true
        fixture.presenter.confirm()
        let old = try XCTUnwrap(fixture.validator.delegates.first)
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 20000)))
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.validator.delegates.count, 2)
        old.didCompleteWarningHandling()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
        try XCTUnwrap(fixture.validator.delegates.last).didCompleteWarningHandling()
        XCTAssertEqual(fixture.interactor.submissions, [1234])
        XCTAssertEqual(fixture.view.starts, 1)
    }

    func testDataRefreshDuringSubmissionCannotUnlockAnotherAttemptOrLoseCompletion() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.presenter.confirm()
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 0)))
        fixture.presenter.didReceiveBlockNumber(result: .success(200))
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.interactor.submissions, [1234])
        fixture.complete(result: .success("submitted-before-refresh"))
        XCTAssertEqual(fixture.router.completions, 1)
        XCTAssertEqual(fixture.view.stops, 1)
    }
}
