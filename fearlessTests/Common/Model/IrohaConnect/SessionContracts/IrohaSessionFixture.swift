import Foundation
import XCTest
@testable import fearless

final class IrohaSessionAccountProbe: IrohaConnectAccountProviding {
    var descriptor: IrohaConnectAccountDescriptor
    var selectedError: Error?
    var signError: Error?
    var invalidSignature = false
    var selectedCalls = 0
    var signed: [(Data, IrohaConnectAccountDescriptor)] = []

    init() throws {
        descriptor = try IrohaConnectAccountDescriptor(
            walletName: "Contract wallet",
            accountID: IrohaSessionVectors.accountID,
            publicKey: XCTUnwrap(Data(hex: IrohaSessionVectors.accountPublicKeyHex))
        )
    }

    func selectedAccount() throws -> IrohaConnectAccountDescriptor {
        selectedCalls += 1
        if let selectedError {
            throw selectedError
        }
        return descriptor
    }

    func sign(_ message: Data, for account: IrohaConnectAccountDescriptor) throws -> Data {
        signed.append((message, account))
        if let signError {
            throw signError
        }
        if invalidSignature {
            return Data(repeating: 0, count: 64)
        }
        if message == Data("canonical Uranai contract call".utf8) {
            return try XCTUnwrap(Data(hex: IrohaSessionVectors.signSignatureHex))
        }
        return try XCTUnwrap(Data(hex: IrohaSessionVectors.approvalSignatureHex))
    }
}

final class IrohaSessionDelegateProbe: IrohaConnectSessionServiceDelegate {
    var connectionRequests: [(IrohaConnectOpenFrame, IrohaConnectAccountDescriptor)] = []
    var signatureRequests: [(IrohaConnectSignRawRequest, IrohaConnectAccountDescriptor)] = []
    var approved = 0
    var completed = 0
    var closures: [Error?] = []
    var callbacksOnMain: [Bool] = []
    var callbackSessions: [ObjectIdentifier] = []

    private func record(_ session: IrohaConnectSessionService) {
        callbacksOnMain.append(Thread.isMainThread)
        callbackSessions.append(ObjectIdentifier(session))
    }

    func irohaConnectSession(_ session: IrohaConnectSessionService, requestsConnection open: IrohaConnectOpenFrame, account: IrohaConnectAccountDescriptor) {
        record(session)
        connectionRequests.append((open, account))
    }

    func irohaConnectSessionDidApprove(_ session: IrohaConnectSessionService) {
        record(session)
        approved += 1
    }

    func irohaConnectSession(_ session: IrohaConnectSessionService, requestsSignature request: IrohaConnectSignRawRequest, account: IrohaConnectAccountDescriptor) {
        record(session)
        signatureRequests.append((request, account))
    }

    func irohaConnectSessionDidCompleteSignature(_ session: IrohaConnectSessionService) {
        record(session)
        completed += 1
    }

    func irohaConnectSession(_ session: IrohaConnectSessionService, didCloseWith error: Error?) {
        record(session)
        closures.append(error)
    }
}

@MainActor
final class IrohaSessionFixture {
    struct Timer {
        let queue: DispatchQueue
        let delay: TimeInterval
        let item: DispatchWorkItem
    }

    final class IO: @unchecked Sendable {
        var task: URLSessionWebSocketTask?
        var resumes = 0
        var cancelled: [URLSessionWebSocketTask] = []
        var receivers: [IrohaConnectSessionEnvironment.ReceiveCompletion] = []
        var sent: [Data] = []
        var completions: [IrohaConnectSessionEnvironment.SendCompletion] = []
        var timers: [Timer] = []
        let started = DispatchSemaphore(value: 0)
        var environment: IrohaConnectSessionEnvironment {
            IrohaConnectSessionEnvironment(
                resume: { [self] task in self.task = task; resumes += 1 },
                receive: { [self] _, completion in receivers.append(completion) },
                send: { [self] _, message, completion in
                    if case let .data(data) = message {
                        sent.append(data)
                    }
                    completions.append(completion)
                },
                cancel: { [self] task in cancelled.append(task); task.cancel(with: .goingAway, reason: nil) },
                schedule: {
                    [self] queue, delay, item in timers.append(Timer(queue: queue, delay: delay, item: item)); if delay == 20 {
                        started.signal()
                    }
                }
            )
        }
    }

    let io = IO()
    let provider: IrohaSessionAccountProbe
    let output = IrohaSessionDelegateProbe()
    let session: IrohaConnectSessionService
    private let delegateSession = URLSession(configuration: .ephemeral)

    init() throws {
        provider = try IrohaSessionAccountProbe()
        session = try IrohaConnectSessionService(
            handoff: IrohaConnectWalletURI.parse(IrohaSessionVectors.walletURI),
            accountProvider: provider,
            ephemeralPrivateKey: Data(repeating: 0x55, count: 32),
            environment: io.environment
        )
        session.delegate = output
    }

    func start() async throws {
        session.start()
        XCTAssertEqual(io.started.wait(timeout: .now() + 3), .success)
        await settle()
    }

    func settle() async {
        // Every IO callback enqueues work on this serial queue. Its synchronous
        // barrier followed by the main-queue barrier drains delegate delivery.
        if let queue = io.timers.first?.queue {
            queue.sync {}
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        if let queue = io.timers.first?.queue {
            queue.sync {}
        }
    }

    func open(protocol negotiated: String? = nil) async throws {
        let task = try XCTUnwrap(io.task)
        session.urlSession(delegateSession, webSocketTask: task, didOpenWithProtocol: negotiated ?? session.handoff.webSocketSubprotocol)
        await settle()
    }

    func receive(_ result: Swift.Result<URLSessionWebSocketTask.Message, Error>, at index: Int? = nil) async throws {
        let callback = try XCTUnwrap(index.map { io.receivers[$0] } ?? io.receivers.last)
        callback(result)
        await settle()
    }

    func frame(_ hex: String) async throws {
        try await receive(.success(.data(XCTUnwrap(Data(hex: hex)))))
    }

    func completeSend(_ error: Error? = nil, at index: Int? = nil) async throws {
        let completion = try XCTUnwrap(index.map { io.completions[$0] } ?? io.completions.last)
        completion(error)
        await settle()
    }

    func approve() async throws {
        session.approveConnection(for: provider.descriptor)
        await settle()
        try await completeSend()
    }

    func ready() async throws {
        try await start()
        try await open()
        try await frame(IrohaSessionVectors.openFrameHex)
        try await approve()
    }

    func pending() async throws {
        try await ready()
        try await frame(IrohaSessionVectors.requestFrameHex)
    }

    func fire(_ delay: TimeInterval) async throws {
        let timer = try XCTUnwrap(io.timers.last(where: { $0.delay == delay }))
        timer.queue.sync { timer.item.perform() }
        await settle()
    }

    func remoteClose() async throws {
        try session.urlSession(delegateSession, webSocketTask: XCTUnwrap(io.task), didCloseWith: .normalClosure, reason: nil)
        await settle()
    }

    func close() async {
        session.close()
        await settle()
        delegateSession.invalidateAndCancel()
    }

    func assertClosed(_ error: IrohaConnectSessionServiceError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(output.closures.count, 1, file: file, line: line)
        XCTAssertEqual((output.closures.first ?? nil) as? IrohaConnectSessionServiceError, error, file: file, line: line)
        XCTAssertEqual(io.cancelled.count, 1, file: file, line: line)
        XCTAssertTrue(io.timers.allSatisfy { $0.item.isCancelled }, file: file, line: line)
        XCTAssertTrue(output.callbacksOnMain.allSatisfy { $0 }, file: file, line: line)
        XCTAssertTrue(output.callbackSessions.allSatisfy { $0 == ObjectIdentifier(session) }, file: file, line: line)
    }
}
