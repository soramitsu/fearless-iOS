import XCTest
@testable import fearless

class IrohaSessionContractCase: XCTestCase {
    typealias Vectors = IrohaConnectWebVectors

    final class DelegateSpy: IrohaConnectSessionServiceDelegate {
        var connections: [(IrohaConnectOpenFrame, IrohaConnectAccountDescriptor)] = []
        var onApprove: (() -> Void)?
        var onComplete: (() -> Void)?
        var approvals = 0
        var signatures: [IrohaConnectPendingSignature] = []
        var completions = 0
        var notices: [IrohaConnectNotice] = []
        var closes: [Error?] = []

        func irohaConnectSession(
            _: IrohaConnectSessionService,
            requestsConnection open: IrohaConnectOpenFrame,
            account: IrohaConnectAccountDescriptor
        ) {
            connections.append((open, account))
        }

        func irohaConnectSessionDidApprove(_: IrohaConnectSessionService) {
            approvals += 1
            onApprove?()
        }

        func irohaConnectSession(_: IrohaConnectSessionService, requestsSignature request: IrohaConnectPendingSignature) {
            signatures.append(request)
        }

        func irohaConnectSessionDidCompleteSignature(_: IrohaConnectSessionService) {
            completions += 1
            onComplete?()
        }

        func irohaConnectSession(_: IrohaConnectSessionService, didRefuse notice: IrohaConnectNotice) {
            notices.append(notice)
        }

        func irohaConnectSession(_: IrohaConnectSessionService, didCloseWith error: Error?) {
            closes.append(error)
        }
    }

    struct Fixture {
        let service: IrohaConnectSessionService
        let transport: IrohaConnectFakeTransport
        let signer: IrohaConnectFixedSigner
        let delegate: DelegateSpy
        let queue: DispatchQueue
    }

    func makeFixture(timings: IrohaConnectSessionTimings = IrohaConnectSessionTimings()) -> Fixture {
        Fixture.make(timings: timings)
    }

    func receiveOpen(_ fixture: Fixture) {
        fixture.service.start()
        XCTAssertTrue(CovJWait.until { fixture.transport.openCount == 1 })
        fixture.transport.onMessage?(appFrames[0])
        XCTAssertTrue(CovJWait.until { fixture.delegate.connections.count == 1 })
    }

    func openAndApprove(_ fixture: Fixture) throws {
        receiveOpen(fixture)
        fixture.service.approveConnection(for: Vectors.sessionAccount)
        XCTAssertTrue(CovJWait.until { fixture.delegate.approvals == 1 })
    }

    func receiveTransfer(_ fixture: Fixture) throws -> IrohaConnectPendingSignature {
        fixture.transport.onMessage?(appFrames[1])
        XCTAssertTrue(CovJWait.until { fixture.delegate.signatures.count == 1 })
        return try XCTUnwrap(fixture.delegate.signatures.first)
    }

    func assertLateDeliveryIsIgnored(
        _ fixture: Fixture,
        onSuccess: (@escaping () -> Void) -> Void,
        perform: () -> Void
    ) throws {
        let sent = expectation(description: "relay holds the outbound frame")
        let success = expectation(description: "no success after disconnect")
        success.isInverted = true
        var complete: ((Error?) -> Void)?
        onSuccess { success.fulfill() }
        fixture.transport.onSend = { _, callback in
            complete = callback
            sent.fulfill()
        }
        perform()
        wait(for: [sent], timeout: 2)
        fixture.transport.onClose?(nil)
        XCTAssertTrue(CovJWait.until { fixture.delegate.closes.count == 1 })
        try XCTUnwrap(complete)(nil)
        wait(for: [success], timeout: 0.2)
    }
}

extension IrohaSessionContractCase.Fixture {
    static func make(timings: IrohaConnectSessionTimings = .init()) -> Self {
        let transport = IrohaConnectFakeTransport()
        let account = IrohaConnectWebVectors.sessionAccount
        let walletFrames = IrohaSessionVectors.walletFrames
        let queue = DispatchQueue(label: "iroha.test.session")
        let walletKeyPair = { () -> IrohaConnectWalletKeyPair in
            // swiftlint:disable:next force_try
            try! IrohaConnectWalletKeyPair(rawPrivateKey: IrohaConnectWebVectors.bytes("session", "walletPrivateKeyHex"))
        }
        let signer = IrohaConnectFixedSigner(account: account)
        // The web wallet's signatures, keyed by the bytes the iOS wallet must ask to sign.
        let engine = IrohaConnectProtocolEngine(link: IrohaConnectWebVectors.sessionLink)
        _ = try? engine.receive(IrohaSessionVectors.appFrames[0]) { account }
        if let preimage = try? engine.approvalPreimage(walletKeyPair: walletKeyPair()) {
            signer.signatures[preimage] = IrohaConnectWebVectors.approveSignature(walletFrames[0])
        }
        signer.signatures[Data(irohaConnectHex: IrohaConnectWebVectors.string("session", "transferPayloadHashHex")) ?? Data()] =
            IrohaConnectWebVectors.bytes("session", "transferSignatureHex")
        let service = IrohaConnectSessionService(
            handoff: IrohaConnectWebVectors.sessionLink,
            accountProvider: signer,
            transport: transport,
            timings: timings,
            makeWalletKeyPair: walletKeyPair,
            makeRequestID: { UUID().uuidString },
            queue: queue
        )
        let delegate = IrohaSessionContractCase.DelegateSpy()
        service.delegate = delegate
        return Self(service: service, transport: transport, signer: signer, delegate: delegate, queue: queue)
    }

    func settle() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.queue.async { DispatchQueue.main.async { continuation.resume() } }
            }
        }
    }
}
