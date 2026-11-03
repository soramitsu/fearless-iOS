import Foundation
import XCTest
@testable import fearless

@MainActor
class IrohaSessionContractCase: XCTestCase {
    func fixture() throws -> IrohaSessionFixture {
        let fixture = try IrohaSessionFixture()
        addTeardownBlock { await fixture.close() }
        return fixture
    }
}

@MainActor
final class IrohaSessionTransportTests: IrohaSessionContractCase {
    func testStartUsesBoundAuthenticatedURLAndOneTwentySecondTimer() async throws {
        let f = try fixture()
        try await f.start()
        let request = try XCTUnwrap(f.io.task?.originalRequest)
        XCTAssertEqual(request.url, f.session.handoff.webSocketURL)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Sec-WebSocket-Protocol"), f.session.handoff.webSocketSubprotocol)
        XCTAssertEqual(request.timeoutInterval, 20)
        XCTAssertEqual(f.io.resumes, 1)
        XCTAssertEqual(f.io.timers.map(\.delay), [20])
        XCTAssertTrue(f.io.receivers.isEmpty)
    }

    func testRepeatedStartDoesNotCreateAnotherSocket() async throws {
        let f = try fixture()
        try await f.start()
        f.session.start()
        await f.settle()
        XCTAssertEqual(f.io.resumes, 1)
        XCTAssertEqual(f.io.timers.count, 1)
    }

    func testAuthenticatedOpenCancelsConnectTimerAndStartsReceiving() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        XCTAssertTrue(f.io.timers[0].item.isCancelled)
        XCTAssertEqual(f.io.timers.map(\.delay), [20, 900])
        XCTAssertEqual(f.io.receivers.count, 1)
        XCTAssertTrue(f.output.closures.isEmpty)
    }

    func testWrongSubprotocolClosesWithoutReadingAnyFrames() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open(protocol: "unexpected")
        f.assertClosed(.authenticationFailed)
        XCTAssertTrue(f.io.receivers.isEmpty)
        XCTAssertEqual(f.provider.selectedCalls, 0)
    }

    func testConnectDeadlineClosesSocketBeforeAuthentication() async throws {
        let f = try fixture()
        try await f.start()
        try await f.fire(20)
        f.assertClosed(.connectTimedOut)
    }

    func testSessionExpiryClosesAnAuthenticatedConnection() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.fire(900)
        f.assertClosed(.sessionExpired)
    }

    func testCloseIsIdempotentAndPreventsRestart() async throws {
        let f = try fixture()
        try await f.start()
        await f.close()
        await f.close()
        f.session.start()
        await f.settle()
        XCTAssertEqual(f.output.closures.count, 1)
        XCTAssertNil(f.output.closures[0])
        XCTAssertEqual(f.io.cancelled.count, 1)
        XCTAssertEqual(f.io.resumes, 1)
    }

    func testRemoteCloseReportsUnavailableOnce() async throws {
        let f = try fixture()
        try await f.start()
        try await f.remoteClose()
        try await f.remoteClose()
        f.assertClosed(.transportUnavailable)
    }

    func testReceiveFailurePreservesUnderlyingError() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        let error = NSError(domain: "session.receive", code: 41)
        try await f.receive(.failure(error))
        XCTAssertEqual(f.output.closures.count, 1)
        XCTAssertTrue((f.output.closures[0] as NSError?) === error)
        XCTAssertEqual(f.io.receivers.count, 1)
        XCTAssertEqual(f.io.cancelled.count, 1)
    }

    func testTextFramesAreRejectedBeforeAccountAccess() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.receive(.success(.string("unsupported")))
        f.assertClosed(.unexpectedMessage)
        XCTAssertEqual(f.provider.selectedCalls, 0)
    }

    func testMalformedBinaryClosesWithoutRequestingApproval() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.receive(.success(.data(Data([0, 1, 2]))))
        XCTAssertEqual(f.output.closures.count, 1)
        XCTAssertNotNil(f.output.closures[0])
        XCTAssertTrue(f.output.connectionRequests.isEmpty)
        XCTAssertEqual(f.io.receivers.count, 1)
    }

    func testUnexpectedPongClosesWithoutCreatingRequest() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.frame(IrohaSessionVectors.pongFrameHex)
        f.assertClosed(.unexpectedMessage)
        XCTAssertTrue(f.output.connectionRequests.isEmpty)
    }

    func testSuccessfulReceiveArrivingAfterCloseCannotRequestAccountOrApproval() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        await f.close()
        try await f.frame(IrohaSessionVectors.openFrameHex)
        XCTAssertEqual(f.provider.selectedCalls, 0)
        XCTAssertTrue(f.output.connectionRequests.isEmpty)
        XCTAssertEqual(f.output.closures.count, 1)
    }

    func testLateOpenAndRemoteCloseCannotReviveClosedSession() async throws {
        let f = try fixture()
        try await f.start()
        await f.close()
        try await f.open()
        try await f.remoteClose()
        XCTAssertTrue(f.io.receivers.isEmpty)
        XCTAssertEqual(f.io.timers.count, 1)
        XCTAssertEqual(f.output.closures.count, 1)
    }
}
