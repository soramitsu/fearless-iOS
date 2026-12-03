import XCTest
@testable import fearless

final class IrohaSessionSignatureTests: IrohaSessionContractCase {
    func testRequestBeforeConnectionApprovalCannotSign() {
        let fixture = makeFixture()
        receiveOpen(fixture)
        fixture.transport.onMessage?(appFrames[1])
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertTrue(fixture.delegate.signatures.isEmpty)
        XCTAssertTrue(fixture.signer.signedMessages.isEmpty)
    }

    func testWrongRequestIdentifierCannotAuthorizeTheOnscreenTransaction() throws {
        let fixture = makeFixture()
        try openAndApprove(fixture)
        let request = try receiveTransfer(fixture)
        fixture.service.approveSignature(requestID: request.requestID + "-stale")
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertEqual(fixture.signer.signedMessages.count, 1)
        XCTAssertEqual(fixture.transport.sent, [walletFrames[0]])
        XCTAssertEqual(fixture.delegate.completions, 0)
    }

    func testSecondRequestCannotReplaceThePendingTransaction() throws {
        let fixture = makeFixture()
        try openAndApprove(fixture)
        let first = try receiveTransfer(fixture)
        fixture.transport.onMessage?(appFrames[2])
        XCTAssertTrue(CovJWait.until { fixture.delegate.notices == [.requestInProgress] })
        XCTAssertEqual(fixture.delegate.signatures.count, 1)
        fixture.service.approveSignature(requestID: first.requestID)
        XCTAssertTrue(CovJWait.until { fixture.delegate.completions == 1 })
        XCTAssertEqual(fixture.signer.signedMessages.last, first.payloadHash)
    }

    func testRepeatedApprovalCannotSignTheSameTransactionTwice() throws {
        let fixture = makeFixture()
        try openAndApprove(fixture)
        let request = try receiveTransfer(fixture)
        fixture.service.approveSignature(requestID: request.requestID)
        XCTAssertTrue(CovJWait.until { fixture.delegate.completions == 1 })
        fixture.service.approveSignature(requestID: request.requestID)
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertEqual(fixture.signer.signedMessages.filter { $0 == request.payloadHash }.count, 1)
        XCTAssertEqual(fixture.transport.sent, Array(walletFrames.prefix(2)))
        XCTAssertEqual(fixture.delegate.completions, 1)
    }

    func testSigningFailureCannotReportAResultToTheApp() throws {
        let fixture = makeFixture()
        try openAndApprove(fixture)
        let request = try receiveTransfer(fixture)
        fixture.signer.signingError = IrohaConnectAccountProviderError.accountMismatch
        fixture.service.approveSignature(requestID: request.requestID)
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertEqual(fixture.delegate.closes.first as? IrohaConnectAccountProviderError, .accountMismatch)
        XCTAssertEqual(fixture.transport.sent, [walletFrames[0]])
        XCTAssertEqual(fixture.delegate.completions, 0)
    }

    func testSignatureResultSendFailureIsReportedWithoutCompletion() throws {
        let fixture = makeFixture()
        try openAndApprove(fixture)
        let request = try receiveTransfer(fixture)
        fixture.transport.sendError = URLError(.timedOut)
        fixture.service.approveSignature(requestID: request.requestID)
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertEqual((fixture.delegate.closes.first as? URLError)?.code, .timedOut)
        XCTAssertEqual(fixture.transport.sent, Array(walletFrames.prefix(2)))
        XCTAssertEqual(fixture.delegate.completions, 0)
    }

    func testSignatureResultDeliveryAfterRemoteCloseCannotAnnounceSuccess() throws {
        let fixture = makeFixture()
        try openAndApprove(fixture)
        let request = try receiveTransfer(fixture)
        try assertLateDeliveryIsIgnored(fixture, onSuccess: { fixture.delegate.onComplete = $0 }) {
            fixture.service.approveSignature(requestID: request.requestID)
        }
        XCTAssertEqual(fixture.delegate.completions, 0)
    }
}
