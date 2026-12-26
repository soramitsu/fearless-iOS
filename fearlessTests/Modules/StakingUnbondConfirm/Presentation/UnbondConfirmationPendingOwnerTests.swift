import XCTest
@testable import fearless

@MainActor
final class UnbondConfirmationPendingOwnerTests: XCTestCase {
    func testPendingCompletionCannotNavigateThroughAReplacementView() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1)
        let replacement = UnbondConfirmationPresentationView()
        f.presenter.view = replacement
        f.presenter.didSubmitUnbonding(result: .success("synthetic-original-review-hash"))
        XCTAssertEqual(replacement.starts, 0)
        XCTAssertEqual(replacement.stops, 0)
        XCTAssertTrue(f.router.completions.isEmpty)
        XCTAssertEqual(f.router.failures, 0)
    }

    func testPendingCompletionAfterBackCannotNavigateFromDismissedReview() throws {
        let f = try UnbondConfirmationPresentationFixture()
        f.ready()
        f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1)
        f.presenter.didTapBackButton()
        f.presenter.didSubmitUnbonding(result: .success("synthetic-dismissed-review-hash"))
        XCTAssertEqual(f.router.dismissals, 1)
        XCTAssertTrue(f.router.completions.isEmpty)
        XCTAssertEqual(f.router.failures, 0)
        f.presenter.confirm()
        XCTAssertEqual(f.input.submissions.count, 1)
    }
}
