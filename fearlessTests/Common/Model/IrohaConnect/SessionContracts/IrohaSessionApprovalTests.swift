import XCTest
@testable import fearless

final class IrohaSessionApprovalTests: IrohaSessionContractCase {
    func testApprovalBeforeAnyOpenCannotUseSigningMaterial() {
        let fixture = makeFixture()
        fixture.service.approveConnection(for: Vectors.sessionAccount)
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertEqual(fixture.delegate.closes.first as? IrohaConnectAccountProviderError, .accountMismatch)
        XCTAssertTrue(fixture.signer.signedMessages.isEmpty)
        XCTAssertTrue(fixture.transport.sent.isEmpty)
        XCTAssertEqual(fixture.delegate.approvals, 0)
    }

    func testApprovalSigningFailureCannotSendAnyFrame() {
        let fixture = makeFixture()
        receiveOpen(fixture)
        fixture.signer.signingError = IrohaConnectAccountProviderError.accountUnavailable
        fixture.service.approveConnection(for: Vectors.sessionAccount)
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertEqual(fixture.delegate.closes.first as? IrohaConnectAccountProviderError, .accountUnavailable)
        XCTAssertTrue(fixture.transport.sent.isEmpty)
        XCTAssertEqual(fixture.delegate.approvals, 0)
    }

    func testFailedApprovalDeliveryReportsTheTransportError() {
        let fixture = makeFixture()
        receiveOpen(fixture)
        fixture.transport.sendError = URLError(.networkConnectionLost)
        fixture.service.approveConnection(for: Vectors.sessionAccount)
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertEqual((fixture.delegate.closes.first as? URLError)?.code, .networkConnectionLost)
        XCTAssertEqual(fixture.transport.sent, [walletFrames[0]])
        XCTAssertEqual(fixture.delegate.approvals, 0)
    }

    func testApprovalDeliveryAfterRemoteCloseCannotAnnounceSuccess() throws {
        let fixture = makeFixture()
        receiveOpen(fixture)
        try assertLateDeliveryIsIgnored(fixture, onSuccess: { fixture.delegate.onApprove = $0 }) {
            fixture.service.approveConnection(for: Vectors.sessionAccount)
        }
        XCTAssertEqual(fixture.delegate.approvals, 0)
    }
}
