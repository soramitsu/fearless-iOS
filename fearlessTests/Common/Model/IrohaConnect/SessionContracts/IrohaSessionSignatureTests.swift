import Foundation
import XCTest
@testable import fearless

@MainActor
final class IrohaSessionSignatureTests: IrohaSessionContractCase {
    func testEncryptedRequestPublishesExactDomainMessageAndAccount() async throws {
        let f = try fixture()
        try await f.pending()
        XCTAssertEqual(f.output.signatureRequests.count, 1)
        XCTAssertEqual(f.output.signatureRequests[0].0.domain, IrohaConnectPermissions.contractCallSignatureDomain)
        XCTAssertEqual(f.output.signatureRequests[0].0.message, Data("canonical Uranai contract call".utf8))
        XCTAssertEqual(f.output.signatureRequests[0].1, f.provider.descriptor)
        XCTAssertEqual(f.io.timers.map(\.delay), [20, 900, 90])
        XCTAssertFalse(try XCTUnwrap(f.io.timers.last).item.isCancelled)
        XCTAssertEqual(f.provider.signed.count, 1)
        XCTAssertTrue(f.output.callbacksOnMain.allSatisfy { $0 })
    }

    func testSignatureApprovalSignsOnlyPendingMessageAndSendsCanonicalResult() async throws {
        let f = try fixture()
        try await f.pending()
        f.session.approveSignature(for: f.provider.descriptor)
        await f.settle()
        XCTAssertEqual(f.provider.signed.count, 2)
        XCTAssertEqual(f.provider.signed[1].0, Data("canonical Uranai contract call".utf8))
        XCTAssertEqual(f.provider.signed[1].1, f.provider.descriptor)
        XCTAssertEqual(f.io.sent.last, try XCTUnwrap(Data(hex: IrohaSessionVectors.resultFrameHex)))
        XCTAssertTrue(try XCTUnwrap(f.io.timers.last).item.isCancelled)
        XCTAssertEqual(f.output.completed, 0)
        try await f.completeSend()
        XCTAssertEqual(f.output.completed, 1)
        XCTAssertTrue(f.output.closures.isEmpty)
    }

    func testRequestDeadlineClosesAndPreventsFurtherSigning() async throws {
        let f = try fixture()
        try await f.pending()
        try await f.fire(90)
        f.assertClosed(.requestTimedOut)
        f.session.approveSignature(for: f.provider.descriptor)
        await f.settle()
        XCTAssertEqual(f.provider.signed.count, 1)
        XCTAssertEqual(f.output.completed, 0)
    }

    func testConcurrentSecondRequestIsRejectedWithoutReplacingPendingApproval() async throws {
        let f = try fixture()
        try await f.pending()
        try await f.frame(IrohaSessionVectors.requestFrameHex)
        XCTAssertEqual(f.output.signatureRequests.count, 1)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectError, .invalidState)
        XCTAssertEqual(f.provider.signed.count, 1)
    }

    func testEncryptedRequestBeforeConnectionApprovalCannotRequestSignature() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.frame(IrohaSessionVectors.openFrameHex)
        try await f.frame(IrohaSessionVectors.requestFrameHex)
        XCTAssertTrue(f.output.signatureRequests.isEmpty)
        XCTAssertTrue(f.provider.signed.isEmpty)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectError, .invalidState)
    }

    func testSignatureApprovalWithoutPendingRequestDoesNotSign() async throws {
        let f = try fixture()
        try await f.ready()
        f.session.approveSignature(for: f.provider.descriptor)
        await f.settle()
        XCTAssertEqual(f.provider.signed.count, 1)
        XCTAssertEqual(f.output.completed, 0)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectError, .invalidState)
    }

    func testSignatureApprovalRejectsSubstitutedAccount() async throws {
        let f = try fixture()
        try await f.pending()
        let other = IrohaConnectAccountDescriptor(walletName: "Changed", accountID: f.provider.descriptor.accountID, publicKey: f.provider.descriptor.publicKey)
        f.session.approveSignature(for: other)
        await f.settle()
        XCTAssertEqual(f.provider.signed.count, 1)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectAccountProviderError, .accountMismatch)
    }

    func testSignatureProviderFailureDoesNotSendResultOrComplete() async throws {
        let f = try fixture()
        try await f.pending()
        f.provider.signError = IrohaConnectAccountProviderError.signingFailed
        f.session.approveSignature(for: f.provider.descriptor)
        await f.settle()
        XCTAssertEqual(f.io.sent.count, 1)
        XCTAssertEqual(f.output.completed, 0)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectAccountProviderError, .signingFailed)
    }

    func testInvalidSignatureResultIsRejectedByRealProtocolEngine() async throws {
        let f = try fixture()
        try await f.pending()
        f.provider.invalidSignature = true
        f.session.approveSignature(for: f.provider.descriptor)
        await f.settle()
        XCTAssertEqual(f.io.sent.count, 1)
        XCTAssertEqual(f.output.completed, 0)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectError, .invalidSignature)
    }

    func testResultSendFailurePreservesErrorAndDoesNotComplete() async throws {
        let f = try fixture()
        try await f.pending()
        f.session.approveSignature(for: f.provider.descriptor)
        await f.settle()
        let error = NSError(domain: "session.result", code: 49)
        try await f.completeSend(error)
        XCTAssertEqual(f.output.completed, 0)
        XCTAssertTrue((f.output.closures[0] as NSError?) === error)
    }

    func testResultSendCompletionAfterCloseCannotReportSuccess() async throws {
        let f = try fixture()
        try await f.pending()
        f.session.approveSignature(for: f.provider.descriptor)
        await f.settle()
        await f.close()
        try await f.completeSend()
        XCTAssertEqual(f.output.completed, 0)
        XCTAssertEqual(f.output.closures.count, 1)
    }

    func testRepeatedSignatureApprovalCannotSignTheSameRequestTwice() async throws {
        let f = try fixture()
        try await f.pending()
        f.session.approveSignature(for: f.provider.descriptor)
        await f.settle()
        f.session.approveSignature(for: f.provider.descriptor)
        await f.settle()
        XCTAssertEqual(f.provider.signed.count, 2)
        XCTAssertEqual(f.io.sent.count, 2)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectError, .invalidState)
    }
}
