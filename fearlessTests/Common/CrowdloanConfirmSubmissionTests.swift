import BigInt
import XCTest
@testable import fearless

@MainActor
final class CrowdloanConfirmSubmissionTests: XCTestCase {
    func testCurrentConfirmationSubmitsExactAtomicAmountAndCompletes() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.interactor.submissions, [1234])
        XCTAssertEqual(fixture.view.starts, 1)
        fixture.complete(result: .success("0x1234"))
        XCTAssertEqual(fixture.view.stops, 1)
        XCTAssertEqual(fixture.router.completions, 1)
    }

    func testRepeatedConfirmationWhileSubmittingSubmitsOnlyOnce() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.presenter.confirm(); fixture.presenter.confirm()
        XCTAssertEqual(fixture.interactor.submissions, [1234])
        XCTAssertEqual(fixture.view.starts, 1)
    }

    func testRepeatedConfirmationWhileValidationIsHeldUsesOneRequest() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.validator.holdsValidation = true
        fixture.presenter.confirm(); fixture.presenter.confirm()
        XCTAssertEqual(fixture.validator.delegates.count, 1)
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
        for delegate in fixture.validator.delegates {
            delegate.didCompleteWarningHandling()
        }
        XCTAssertEqual(fixture.interactor.submissions, [1234])
    }

    func testCurrentWarningAcknowledgementSubmitsExactlyOnce() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.validator.holdsValidation = true
        fixture.presenter.confirm()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
        let delegate = try XCTUnwrap(fixture.validator.delegates.first)
        delegate.didCompleteWarningHandling(); delegate.didCompleteWarningHandling()
        XCTAssertEqual(fixture.interactor.submissions, [1234])
    }

    func testFailureEndsLoadingAndAllowsExplicitRetry() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.presenter.confirm()
        fixture.complete(result: .failure(URLError(.timedOut)))
        XCTAssertEqual(fixture.view.stops, 1)
        XCTAssertEqual(fixture.router.errors.count, 1)
        XCTAssertEqual(fixture.router.fallbackErrors, 1)
        XCTAssertEqual(fixture.router.completions, 0)
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.interactor.submissions, [1234, 1234])
    }

    func testHandledSubmissionErrorDoesNotPresentFallback() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.router.handlesErrors = true
        fixture.presenter.confirm()
        fixture.complete(result: .failure(URLError(.cannotConnectToHost)))
        XCTAssertEqual((fixture.router.errors.first as? URLError)?.code, .cannotConnectToHost)
        XCTAssertEqual(fixture.router.fallbackErrors, 0)
    }

    func testDuplicateCompletionDoesNotNavigateTwiceOrRestartSubmission() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.presenter.confirm()
        fixture.complete(result: .success("0x1234"))
        fixture.complete(result: .success("0x1234"))
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.router.completions, 1)
        XCTAssertEqual(fixture.view.stops, 1)
        XCTAssertEqual(fixture.interactor.submissions, [1234])
    }

    func testCallbackWithoutSubmissionDoesNotNavigate() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.complete(result: .success("unexpected"))
        XCTAssertEqual(fixture.router.completions, 0)
        XCTAssertEqual(fixture.view.stops, 0)
    }
}
