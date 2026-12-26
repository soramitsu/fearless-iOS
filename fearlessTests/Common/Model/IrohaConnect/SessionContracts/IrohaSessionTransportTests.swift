import XCTest
@testable import fearless

final class IrohaSessionTransportTests: IrohaSessionContractCase {
    func testRepeatedStartAndCloseOpenOneSocketAndReportOneClosure() {
        let fixture = makeFixture()
        fixture.service.start()
        fixture.service.start()
        XCTAssertTrue(CovJWait.until { fixture.transport.openCount == 1 })
        fixture.service.close()
        fixture.service.close()
        fixture.service.start()
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertNil(fixture.delegate.closes.first ?? nil)
        XCTAssertEqual(fixture.transport.openCount, 1)
        XCTAssertEqual(fixture.transport.closeCount, 1)
        XCTAssertTrue(fixture.signer.signedMessages.isEmpty)
    }

    func testMalformedBinaryNeverRequestsAccessToTheAccount() {
        let fixture = makeFixture()
        fixture.service.start()
        XCTAssertTrue(CovJWait.until { fixture.transport.openCount == 1 })
        fixture.transport.onMessage?(Data([0x01, 0x23]))
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertNotNil(fixture.delegate.closes.first ?? nil)
        XCTAssertTrue(fixture.delegate.connections.isEmpty)
        XCTAssertTrue(fixture.signer.signedMessages.isEmpty)
        XCTAssertTrue(fixture.transport.sent.isEmpty)
    }

    func testSocketCallbacksQueuedAfterRemoteCloseCannotReviveSession() {
        let fixture = makeFixture()
        fixture.service.start()
        XCTAssertTrue(CovJWait.until { fixture.transport.openCount == 1 })
        let open = fixture.transport.onOpen
        let message = fixture.transport.onMessage
        let close = fixture.transport.onClose
        close?(nil)
        open?(fixture.service.handoff.webSocketSubprotocol)
        message?(appFrames[0])
        close?(nil)
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        XCTAssertEqual(fixture.delegate.closes.first as? IrohaConnectSessionServiceError, .transportUnavailable)
        XCTAssertEqual(fixture.transport.closeCount, 1)
        XCTAssertTrue(fixture.delegate.connections.isEmpty)
        XCTAssertTrue(fixture.signer.signedMessages.isEmpty)
    }
}
