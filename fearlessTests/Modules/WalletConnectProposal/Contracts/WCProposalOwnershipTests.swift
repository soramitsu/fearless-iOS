import XCTest
@testable import fearless

@MainActor
final class WCProposalOwnershipTests: WCProposalTestCase {
    func testPendingApproveRejectsADuplicateApproveTap() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        await noSubmission(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        XCTAssertEqual(fixture.transport.submitted.count, 1)
    }

    func testPendingRejectRejectsADuplicateRejectTap() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.rejectButtonDidTapped() }
        await noSubmission(fixture) { fixture.presenter.rejectButtonDidTapped() }
        XCTAssertEqual(fixture.transport.submitted.count, 1)
    }

    func testPendingDisconnectRejectsADuplicateDisconnectTap() async throws {
        let fixture = try await ready(active: true)
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        await noSubmission(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        XCTAssertEqual(fixture.transport.disconnected.count, 1)
    }

    func testPendingApprovalDoesNotAlsoSubmitRejectOnDisappearance() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        await noSubmission(fixture) { fixture.presenter.viewDidDisappear() }
        XCTAssertEqual(fixture.transport.submitted.count, 1)
    }

    func testRepeatedDisappearanceRejectsAnUndecidedProposalOnlyOnce() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.viewDidDisappear() }
        await noSubmission(fixture) { fixture.presenter.viewDidDisappear() }
        XCTAssertEqual(fixture.transport.submitted.count, 1)
    }

    func testCompletedApprovalIsNotRejectedWhenItsViewDisappears() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        await succeed(fixture)
        fixture.router.completions[0]()
        await noSubmission(fixture) { fixture.presenter.viewDidDisappear() }
        XCTAssertEqual(fixture.transport.submitted.count, 1)
    }

    func testLateApprovalCannotPresentCompletionAfterBackDismissal() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        fixture.presenter.backButtonDidTapped()
        XCTAssertEqual(fixture.router.dismissals, 1)
        let late = expectation(description: "dismissed proposal cannot present completion")
        late.isInverted = true
        fixture.router.onDone = { late.fulfill() }
        fixture.transport.finish(.success(()))
        await fulfillment(of: [late], timeout: 0.3)
        XCTAssertTrue(fixture.router.completions.isEmpty)
    }

    func testCompletionClosureDismissesItsViewOnlyOnce() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.rejectButtonDidTapped() }
        await succeed(fixture)
        let close = try XCTUnwrap(fixture.router.completions.first)
        close()
        close()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testWarningApprovalAfterBackDoesNotRestartDismissedProposal() async throws {
        let fixture = try await ready(unsupported: true)
        defer { fixture.transport.close() }
        fixture.presenter.mainActionButtonDidTapped()
        let approve = try XCTUnwrap(fixture.router.warnings.first?.first?.handler)
        fixture.presenter.backButtonDidTapped()
        await noSubmission(fixture) { approve() }
        XCTAssertTrue(fixture.transport.submitted.isEmpty)
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testActiveSessionDisappearanceReportsInteractionWithoutDisconnecting() async throws {
        let fixture = try await ready(active: true)
        var interactions = 0
        fixture.view.addOnInteractionDismiss { interactions += 1 }
        await noSubmission(fixture) { fixture.presenter.viewDidDisappear() }
        XCTAssertEqual(interactions, 1)
        XCTAssertTrue(fixture.transport.disconnected.isEmpty)
    }

    func testPendingApprovalRejectsAConflictingRejectTap() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        await noSubmission(fixture) { fixture.presenter.rejectButtonDidTapped() }
        XCTAssertEqual(fixture.transport.submitted.count, 1)
        _ = try approved(fixture)
    }

    func testWarningDecisionCanSubmitOnlyOnce() async throws {
        let fixture = try await ready(unsupported: true)
        defer { fixture.transport.close() }
        fixture.presenter.mainActionButtonDidTapped()
        let actions = try XCTUnwrap(fixture.router.warnings.first)
        await start(fixture) { actions[1].handler?() }
        await noSubmission(fixture) {
            actions[0].handler?()
            actions[1].handler?()
        }
        XCTAssertEqual(fixture.transport.submitted.count, 1)
        guard case .reject = try XCTUnwrap(fixture.transport.submitted.first) else { return XCTFail("Expected reject") }
    }

    func testWarningApprovalIsRefusedAndCannotBeAnsweredAgain() async throws {
        let fixture = try await ready(unsupported: true)
        defer { fixture.transport.close() }
        fixture.presenter.mainActionButtonDidTapped()
        let actions = try XCTUnwrap(fixture.router.warnings.first)
        let refused = expectation(description: "the unsupported method is refused")
        fixture.router.onAlert = { refused.fulfill() }
        await noSubmission(fixture) { actions[0].handler?() }
        await fulfillment(of: [refused], timeout: 2)
        fixture.router.onAlert = nil
        await noSubmission(fixture) {
            actions[0].handler?()
            actions[1].handler?()
        }
        XCTAssertTrue(fixture.transport.submitted.isEmpty)
        XCTAssertEqual(fixture.router.alerts.count, 1)
    }

    func testLateFailureAfterBackCannotPresentAnError() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        fixture.presenter.backButtonDidTapped()
        let late = expectation(description: "dismissed proposal cannot present an error")
        late.isInverted = true
        fixture.router.onAlert = { late.fulfill() }
        fixture.transport.finish(.failure(NSError(domain: "Fixture", code: 3)))
        await fulfillment(of: [late], timeout: 0.3)
        XCTAssertTrue(fixture.router.alerts.isEmpty)
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testRepeatedBackDismissesOnlyOnce() async throws {
        let fixture = try await ready()
        fixture.presenter.backButtonDidTapped()
        fixture.presenter.backButtonDidTapped()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testWarningApprovalAfterDisappearanceCannotRestartRejectedProposal() async throws {
        let fixture = try await ready(unsupported: true)
        defer { fixture.transport.close() }
        fixture.presenter.mainActionButtonDidTapped()
        let approve = try XCTUnwrap(fixture.router.warnings.first?.first?.handler)
        await start(fixture) { fixture.presenter.viewDidDisappear() }
        await noSubmission(fixture) { approve() }
        XCTAssertEqual(fixture.transport.submitted.count, 1)
        guard case .reject = try XCTUnwrap(fixture.transport.submitted.first) else {
            return XCTFail("Expected the dismissed proposal to be rejected")
        }
    }
}
