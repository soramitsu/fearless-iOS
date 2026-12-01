@testable import fearless
import UIKit
import XCTest

@MainActor
final class IrohaCoordinatorAuthorizationTests: IrohaCoordinatorContractCase {
    func testCanonicalPairingCreatesExactSessionAndWaitsForAuthorizationBeforeSigning() async throws {
        let f = try fixture()
        let session = try await f.pair()
        XCTAssertEqual(f.requestedHandoffs, [session.session.handoff])
        XCTAssertEqual(f.visiblePrompts.count, 1)
        XCTAssertTrue(f.authorizations.isEmpty)
        XCTAssertTrue(session.provider.signed.isEmpty)
        XCTAssertTrue(session.io.sent.isEmpty)
    }

    func testCancelledAuthorizationRestoresBothActionsWithoutSigning() async throws {
        let f = try fixture()
        let session = try await f.pair()
        let prompt = try f.prompt()
        try f.requestApproval()
        try XCTUnwrap(f.authorizations.last?.1)(false)
        await f.settle()
        XCTAssertTrue(try f.button("Connect with PIN", in: prompt).isEnabled)
        XCTAssertTrue(try f.button("Reject", in: prompt).isEnabled)
        XCTAssertTrue(session.provider.signed.isEmpty)
        XCTAssertTrue(session.io.sent.isEmpty)
    }

    func testApprovedConnectionSignsExactApprovalAndDismissesOnlyAfterSendCompletes() async throws {
        let f = try fixture()
        let session = try await f.pair()
        try f.requestApproval()
        try XCTUnwrap(f.authorizations.last?.1)(true)
        await f.settle()
        XCTAssertEqual(session.provider.signed.count, 1)
        XCTAssertEqual(session.io.sent, try [XCTUnwrap(Data(hex: IrohaSessionVectors.approvalFrameHex))])
        XCTAssertEqual(f.visiblePrompts.count, 1)
        try await session.completeSend()
        await f.settle()
        XCTAssertTrue(f.visiblePrompts.isEmpty)
    }

    func testSignatureRequiresAnotherAuthorizationAndSignsExactReviewedPayload() async throws {
        let f = try fixture()
        let session = try await f.pair()
        try await f.approveConnection(session)
        try await session.frame(IrohaSessionVectors.requestFrameHex)
        await f.settle()
        XCTAssertEqual(session.provider.signed.count, 1)
        XCTAssertEqual(f.authorizations.count, 1)
        try f.requestApproval(signature: true)
        try XCTUnwrap(f.authorizations.last?.1)(true)
        await f.settle()
        XCTAssertEqual(session.provider.signed.count, 2)
        XCTAssertEqual(session.provider.signed.last?.0, Data("canonical Uranai contract call".utf8))
        try await session.completeSend()
        await f.settle()
        XCTAssertTrue(f.visiblePrompts.isEmpty)
        XCTAssertTrue(f.errors.isEmpty)
    }

    func testRejectClosesSessionWithoutRequestingAuthorizationOrSigning() async throws {
        let f = try fixture()
        let session = try await f.pair()
        try f.button("Reject", in: f.prompt()).sendActions(for: .touchUpInside)
        await f.settle()
        XCTAssertEqual(session.io.cancelled.count, 1)
        XCTAssertNil(session.session.delegate)
        XCTAssertTrue(session.provider.signed.isEmpty)
        XCTAssertTrue(f.authorizations.isEmpty)
        XCTAssertTrue(f.visiblePrompts.isEmpty)
    }

    func testSignatureAuthorizationForClosedPairingCannotApproveReplacementConnection() async throws {
        let f = try fixture()
        let first = try await f.pair()
        try await f.approveConnection(first)
        try await first.frame(IrohaSessionVectors.requestFrameHex)
        await f.settle()
        try f.requestApproval(signature: true)
        let oldCompletion = try XCTUnwrap(f.authorizations.last?.1)
        let replacement = try await f.pair()
        oldCompletion(true)
        await f.settle()
        XCTAssertEqual(first.io.cancelled.count, 1)
        XCTAssertEqual(first.provider.signed.count, 1)
        XCTAssertTrue(replacement.provider.signed.isEmpty, "PIN approval for a signature must not authorize a replacement connection")
        XCTAssertTrue(replacement.io.sent.isEmpty)
    }

    func testAuthorizationAfterRemoteClosureCannotSign() async throws {
        let f = try fixture()
        let session = try await f.pair()
        try f.requestApproval()
        let completion = try XCTUnwrap(f.authorizations.last?.1)
        try await session.remoteClose()
        completion(true)
        await f.settle()
        XCTAssertTrue(session.provider.signed.isEmpty)
        XCTAssertTrue(session.io.sent.isEmpty)
        XCTAssertTrue(f.visiblePrompts.isEmpty)
    }

    func testForegroundTransitionShowsPendingPromptOnce() async throws {
        let f = try fixture()
        f.isActive = false
        let session = try await f.pair()
        XCTAssertTrue(f.visiblePrompts.isEmpty)
        f.isActive = true
        f.center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        f.center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await f.settle()
        XCTAssertEqual(f.visiblePrompts.count, 1)
        XCTAssertTrue(session.provider.signed.isEmpty)
    }

    func testMissingWindowDefersPromptUntilAnActiveWindowExists() async throws {
        let f = try fixture()
        f.exposesWindow = false
        let session = try await f.pair()
        XCTAssertTrue(f.visiblePrompts.isEmpty)
        f.exposesWindow = true
        f.center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await f.settle()
        XCTAssertEqual(f.visiblePrompts.count, 1)
        XCTAssertTrue(session.provider.signed.isEmpty)
    }

    func testOldSessionClosureCannotDismissReplacementPrompt() async throws {
        let f = try fixture()
        let first = try await f.pair()
        let replacement = try await f.pair()
        let prompt = try f.prompt()
        try XCTUnwrap(f.coordinator).irohaConnectSession(first.session, didCloseWith: NSError(domain: "obsolete-session", code: 1))
        await f.settle()
        XCTAssertTrue(try f.prompt() === prompt)
        XCTAssertTrue(f.errors.isEmpty)
        XCTAssertTrue(replacement.provider.signed.isEmpty)
    }

    func testCurrentSessionFailureDismissesPromptAndPreservesErrorDescription() async throws {
        let f = try fixture()
        let session = try await f.pair()
        let error = NSError(domain: "transport-fixture", code: 8, userInfo: [NSLocalizedDescriptionKey: "Synthetic connection loss"])
        try await session.receive(.failure(error))
        await f.settle()
        XCTAssertTrue(f.visiblePrompts.isEmpty)
        XCTAssertEqual(f.errors, ["Synthetic connection loss"])
        XCTAssertTrue(session.provider.signed.isEmpty)
    }

    func testInvalidLinkDoesNotConstructSessionOrDestroyPendingValidPairing() async throws {
        let f = try fixture()
        let session = try await f.pair()
        let prompt = try f.prompt()
        try XCTUnwrap(f.coordinator).start(with: XCTUnwrap(URL(string: "https://example.test/not-pairing")))
        await f.settle()
        XCTAssertEqual(f.requestedHandoffs.count, 1)
        XCTAssertEqual(f.errors.count, 1)
        XCTAssertTrue(try f.prompt() === prompt)
        XCTAssertTrue(session.io.cancelled.isEmpty)
    }

    func testScannerAcceptsOnlyCanonicalPairingLinks() throws {
        let f = try fixture()
        let coordinator = try XCTUnwrap(f.coordinator)
        XCTAssertTrue(coordinator.shouldAccept(rawCode: IrohaSessionVectors.walletURI))
        XCTAssertFalse(coordinator.shouldAccept(rawCode: "https://example.test/connect"))
        XCTAssertFalse(coordinator.shouldAccept(rawCode: "iroha://connect"))
        XCTAssertFalse(coordinator.shouldAccept(rawCode: "not a pairing request"))
        XCTAssertTrue(f.requestedHandoffs.isEmpty)
    }

    func testSessionConstructionFailureIsReportedWithoutPromptOrSigning() throws {
        let f = try fixture()
        f.factoryError = NSError(domain: "fixture-session-construction", code: 1)
        try XCTUnwrap(f.coordinator).start(with: XCTUnwrap(URL(string: IrohaSessionVectors.walletURI)))
        XCTAssertEqual(f.requestedHandoffs.count, 1)
        XCTAssertEqual(f.errors.count, 1)
        XCTAssertTrue(f.visiblePrompts.isEmpty)
        XCTAssertTrue(f.authorizations.isEmpty)
    }

    func testObsoleteConnectionAuthorizationCannotSignNewRequestOnTheSameSession() async throws {
        let f = try fixture()
        let session = try await f.pair()
        try await f.approveConnection(session)
        let oldCompletion = try XCTUnwrap(f.authorizations.first?.1)
        try await session.frame(IrohaSessionVectors.requestFrameHex)
        await f.settle()
        oldCompletion(true)
        await f.settle()
        XCTAssertEqual(session.provider.signed.count, 1)
        XCTAssertEqual(session.io.sent.count, 1)
        try f.requestApproval(signature: true)
        try XCTUnwrap(f.authorizations.last?.1)(true)
        await f.settle()
        XCTAssertEqual(session.provider.signed.count, 2)
        XCTAssertEqual(session.provider.signed.last?.0, Data("canonical Uranai contract call".utf8))
        try await session.completeSend()
        await f.settle()
        XCTAssertTrue(f.visiblePrompts.isEmpty)
    }

    func testReplacementPairingStillRequiresAndAcceptsItsOwnAuthorizationAfterObsoleteCompletion() async throws {
        let f = try fixture()
        let first = try await f.pair()
        try f.requestApproval()
        let obsolete = try XCTUnwrap(f.authorizations.last?.1)
        let replacement = try await f.pair()
        try f.requestApproval()
        let prompt = try f.prompt()
        obsolete(false)
        obsolete(true)
        await f.settle()
        XCTAssertFalse(try f.button("Connect with PIN", in: prompt).isEnabled)
        XCTAssertFalse(try f.button("Reject", in: prompt).isEnabled)
        XCTAssertTrue(first.provider.signed.isEmpty)
        XCTAssertTrue(replacement.provider.signed.isEmpty)
        try XCTUnwrap(f.authorizations.last?.1)(true)
        await f.settle()
        XCTAssertEqual(replacement.provider.signed.count, 1)
        XCTAssertEqual(replacement.io.sent, try [XCTUnwrap(Data(hex: IrohaSessionVectors.approvalFrameHex))])
        try await replacement.completeSend()
        await f.settle()
        XCTAssertTrue(f.visiblePrompts.isEmpty)
    }
}
