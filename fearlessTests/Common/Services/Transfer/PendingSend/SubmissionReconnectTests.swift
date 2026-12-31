import IrohaCrypto
import RobinHood
import SSFExtrinsicKit
import SSFModels
import SSFRuntimeCodingService
import SSFSigner
import Starscream
import XCTest
@testable import fearless
@testable import SSFUtils

/// The socket drops after a node took an extrinsic and before it answered. The engine re-sends unanswered requests on
/// its next socket, and the backend behind that one may refuse a second copy ("bad signature" while it lags). That
/// refusal says nothing about the first copy, so an extrinsic must be written once and its outcome be unknown.
final class SubmissionReconnectTests: XCTestCase {
    private let account = Data(repeating: 0x2A, count: 32)

    override func setUp() {
        super.setUp()
        SubstratePendingSendTestJournal.reset()
    }

    override func tearDown() {
        SubstratePendingSendTestJournal.reset()
        super.tearDown()
    }

    func testAnOperationWhoseSocketDropsIsWrittenOnceAndHeld() async throws {
        let node = try TrackedOperationNode.staking()
        let connection = try DroppingConnection(node: node)
        let calls = SubstrateCallFactoryDefault(runtimeService: node.runtime)

        try await assertWrittenOnceAndHeld(on: connection) {
            let service = node.makeService(account: self.account, engine: connection.connection)
            return await withCheckedContinuation { continuation in
                service.submit(
                    { try $0.adding(call: calls.bondExtra(amount: 5)) },
                    signer: TrackedOperationSigner(),
                    runningIn: .main
                ) { continuation.resume(returning: $0) }
            }
        }
    }

    func testATransferWhoseSocketDropsIsWrittenOnceAndHeld() async throws {
        let node = try TrackedOperationNode.staking()
        let connection = try DroppingConnection(node: node)
        let asset = SendPresenterFixture.chainAsset(chainId: node.chainId, symbol: "TOK", precision: 12)
        let receiver = try account.toAddress(using: .sfSubstrate(42))

        try await assertWrittenOnceAndHeld(on: connection) {
            let service = SubstrateTransferService(
                extrinsicService: SSFExtrinsicKit.ExtrinsicService(
                    accountId: self.account,
                    chainFormat: .sfSubstrate(42),
                    cryptoType: .sr25519,
                    runtimeRegistry: node.runtime,
                    engine: connection.connection,
                    expectedGenesisHash: node.chainId,
                    operationManager: OperationManager()
                ),
                callFactory: SubstrateCallFactoryDefault(runtimeService: node.runtime),
                signer: FixedTransactionSigner(),
                chainId: node.chainId
            )
            let transfer = Transfer(chainAsset: asset, amount: 10, receiver: receiver, tip: nil, appId: nil)
            do {
                return .success(try await service.submit(transfer: transfer))
            } catch {
                return .failure(error)
            }
        }
    }

    /// Whatever a caller asks for: `callMethod` without options asks for a re-send.
    func testTheEngineNeverWritesAnAuthorRequestTwice() async throws {
        let connection = try DroppingConnection(node: TrackedOperationNode.staking())
        connection.answersAfterTheDrop = true
        for method in ["author_submitExtrinsic", "author_submitAndWatchExtrinsic"] {
            connection.dropsSubmissions = true
            let result: Result<String, Error> = await withCheckedContinuation { continuation in
                do {
                    _ = try connection.connection.callMethod(method, params: ["0x00"]) {
                        continuation.resume(returning: $0)
                    }
                } catch {
                    continuation.resume(returning: .failure(error))
                }
            }
            XCTAssertThrowsError(try result.get(), method)
            await eventually("the next socket opens") { connection.isConnected }
        }
        XCTAssertEqual(connection.written("author_submitExtrinsic").count, 1)
        XCTAssertEqual(connection.written("author_submitAndWatchExtrinsic").count, 1)
    }

    /// A subscription opens again after a drop, but opening an extrinsic's watch again submits the extrinsic again.
    func testAWatchedExtrinsicIsNotSubmittedAgainAfterADrop() async throws {
        let connection = try DroppingConnection(node: TrackedOperationNode.staking())
        connection.dropsSubmissions = false
        let ended = Ended()
        _ = try connection.connection.subscribe(
            "author_submitAndWatchExtrinsic",
            params: ["0x00"],
            updateClosure: { (_: JSONRPCSubscriptionUpdate<String>) in },
            failureClosure: { ended.append("watch", unsubscribed: $1) }
        )
        // A watch opened by `callMethod` is followed by a subscription that has no request of its own.
        let followed = JSONRPCSubscription<JSONRPCSubscriptionUpdate<String>>(
            requestId: connection.connection.generateRequestId(),
            requestData: Data(),
            requestOptions: JSONRPCOptions(resendOnReconnect: false),
            updateClosure: { _ in },
            failureClosure: { ended.append("followed", unsubscribed: $1) }
        )
        followed.remoteId = "followed"
        connection.connection.addSubscription(followed)
        _ = try connection.connection.subscribe(
            "chain_subscribeNewHeads",
            params: [String](),
            updateClosure: { (_: JSONRPCSubscriptionUpdate<String>) in },
            failureClosure: { ended.append("heads", unsubscribed: $1) }
        )
        await eventually("both subscriptions open") { connection.openedSubscriptions == 2 }
        connection.settle()

        connection.drop()

        await eventually("the heads are followed again") { connection.written("chain_subscribeNewHeads").count == 2 }
        await eventually("the extrinsic's watchers hear that their watch ended") { ended.names.count == 2 }
        XCTAssertEqual(ended.names.sorted(), ["followed true", "watch true"])
        XCTAssertEqual(connection.written("author_submitAndWatchExtrinsic").count, 1)
        XCTAssertEqual(connection.frames.filter(\.isEmpty).count, 0, "Nothing else was written")
    }

    /// The bytes never left: that is a failure to send, not an unknown outcome, and nothing is sent later.
    func testASubmissionStillWaitingForAConnectionIsReportedAsNotSent() async throws {
        let connection = try DroppingConnection(node: TrackedOperationNode.staking())
        connection.acceptsConnections = false
        connection.drop()
        await eventually("the engine is waiting") { !connection.isConnected }

        let operation = JSONRPCListOperation<String>(
            engine: connection.connection,
            method: RPCMethod.submitExtrinsic,
            parameters: ["0x00"],
            timeout: 1,
            requestOptions: JSONRPCOptions(resendOnReconnect: false)
        )
        OperationQueue().addOperation(operation)
        await eventually("the submission gives up") { operation.isFinished }

        XCTAssertThrowsError(try operation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)) { error in
            XCTAssertEqual(error as? JSONRPCEngineError, .requestNotSent, "\(error)")
        }
        connection.acceptsConnections = true
        connection.connection.retryNow()
        await eventually("the engine connects again") { connection.isConnected }
        connection.settle()
        XCTAssertTrue(connection.written(RPCMethod.submitExtrinsic).isEmpty, "Not sent behind the person's back")
    }

    /// The first confirm's socket drops, the second confirm's does not: one extrinsic may go out.
    private func assertWrittenOnceAndHeld(
        on connection: DroppingConnection,
        file: StaticString = #filePath,
        line: UInt = #line,
        confirm: @escaping () async -> Result<String, Error>
    ) async throws {
        let node = connection.node
        let first = await confirm()
        await eventually("the next socket opens", file: file, line: line) { connection.isConnected }
        connection.settle()

        XCTAssertEqual(node.taken.count, 1, "The first backend took it", file: file, line: line)
        XCTAssertEqual(connection.written(RPCMethod.submitExtrinsic).count, 1, "Written once", file: file, line: line)
        guard case let .failure(lost) = first else { return XCTFail("Expected an unknown outcome", file: file, line: line) }
        XCTAssertEqual(
            lost as? PendingSendError, .outcomeUnknown(hash: try node.hash(at: 0)), "\(lost)", file: file, line: line
        )
        XCTAssertFalse(SubstratePendingSendTestJournal.isEmpty, "The record is kept", file: file, line: line)

        let second = await confirm()
        XCTAssertEqual(node.taken.count, 1, "Both extrinsics would execute", file: file, line: line)
        guard case let .failure(held) = second else { return XCTFail("Expected a refusal", file: file, line: line) }
        XCTAssertEqual(
            held as? PendingSendError, .priorSendUnresolved(canReplace: false), "\(held)", file: file, line: line
        )
    }
}

private final class FixedTransactionSigner: NSObject, TransactionSignerProtocol {
    func sign(_ originalData: Data) throws -> IRSignatureProtocol {
        try SSFSigner.DummySigner(cryptoType: .sr25519).sign(originalData)
    }
}

private final class Ended {
    private let lock = NSLock()
    private var stored: [String] = []

    var names: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func append(_ name: String, unsubscribed: Bool) {
        lock.lock()
        stored.append("\(name) \(unsubscribed)")
        lock.unlock()
    }
}

/// A chain's connection, as the app makes it, to two backends of one address. The first takes an extrinsic and drops
/// the socket instead of answering. The second refuses a copy of what the first took and takes anything else.
private final class DroppingConnection: Engine {
    let node: TrackedOperationNode
    private(set) var connection: FailoverChainConnection!

    private let queue = DispatchQueue(label: "test.fearless.dropping-connection")
    private let observer = Observer()
    private let lock = NSLock()
    private weak var delegate: EngineDelegate?
    private var engine: WebSocketEngine?
    private var storedFrames: [Data] = []
    private var subscriptions = 0
    private var drops = true
    private var accepts = true
    private var answersSubmissions = false

    init(node: TrackedOperationNode) throws {
        self.node = node
        let url = try XCTUnwrap(URL(string: "wss://dropping.invalid"))
        connection = try FailoverChainConnection(
            connectionName: "dropping",
            urls: [url],
            delegate: observer,
            processingQueue: queue,
            logger: Logger.shared,
            engineFactory: { [unowned self, queue] name, url in
                let engine = WebSocketEngine(
                    connectionName: name,
                    url: url,
                    reachabilityManager: AlwaysReachable(),
                    reconnectionStrategy: QuickReconnection(),
                    processingQueue: queue,
                    autoconnect: false,
                    pingInterval: 0
                )
                let socket = WebSocket(request: URLRequest(url: url), engine: self)
                engine.replacementConnectionFactory = { WebSocket(request: $0, engine: self) }
                socket.callbackQueue = queue
                socket.delegate = engine
                engine.connection = socket
                self.engine = engine
                return engine
            }
        )
    }

    deinit {
        connection?.disconnectIfNeeded()
    }

    /// Whether the next extrinsic costs the socket. Used up by it.
    var dropsSubmissions: Bool {
        get { locked { drops } }
        set { locked { drops = newValue } }
    }

    var acceptsConnections: Bool {
        get { locked { accepts } }
        set { locked { accepts = newValue } }
    }

    var answersAfterTheDrop: Bool {
        get { locked { answersSubmissions } }
        set { locked { answersSubmissions = newValue } }
    }

    var openedSubscriptions: Int { locked { subscriptions } }
    var frames: [Data] { locked { storedFrames } }

    var isConnected: Bool {
        guard case .connected = connection.connectionState else { return false }
        return true
    }

    func written(_ method: String) -> [Data] {
        frames.filter { (try? JSONSerialization.jsonObject(with: $0) as? [String: Any])?["method"] as? String == method }
    }

    func drop() {
        emit(.disconnected("The backend restarted", 1006))
    }

    /// Runs every socket event already queued, and those they queue.
    func settle() {
        for _ in 0 ..< 8 {
            queue.sync {}
        }
    }

    // MARK: Engine

    func register(delegate: EngineDelegate) {
        locked { self.delegate = delegate }
    }

    func start(request _: URLRequest) {
        emit(acceptsConnections ? .connected([:]) : .error(URLError(.cannotConnectToHost)))
    }

    func stop(closeCode _: UInt16) {}
    func forceStop() {}

    func write(string: String, completion: (() -> Void)?) {
        write(data: Data(string.utf8), opcode: .textFrame, completion: completion)
    }

    func write(data: Data, opcode: FrameOpCode, completion: (() -> Void)?) {
        defer { completion?() }
        guard opcode == .textFrame else { return }
        locked { storedFrames.append(data) }
        guard let frame = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = frame["id"] as? Int, let method = frame["method"] as? String else { return }
        let params = (frame["params"] as? [Any] ?? []).compactMap { $0 as? String }

        if method.contains("_submit") {
            return submit(id: id, method: method, extrinsic: params.first ?? "")
        }
        if method.contains("_subscribe") {
            return answer(id: id, subscribed())
        }
        do {
            guard let value = try node.reply(to: method, parameters: params) else { return }
            answer(id: id, value)
        } catch {
            answer(id: id, code: -32601, message: "Method not found", data: "\(error)")
        }
    }

    // MARK: Private

    private func submit(id: Int, method: String, extrinsic: String) {
        let drop = locked { () -> Bool in
            defer { drops = false }
            return drops
        }
        if method != RPCMethod.submitExtrinsic || locked({ answersSubmissions }) {
            return drop ? self.drop() : answer(id: id, subscribed())
        }
        if node.taken.contains(extrinsic) {
            return answer(id: id, code: 1010, message: "Invalid Transaction", data: "Transaction has a bad signature")
        }
        guard let hash = try? node.reply(to: method, parameters: [extrinsic]) else { return }
        drop ? self.drop() : answer(id: id, hash)
    }

    private func subscribed() -> String {
        locked {
            subscriptions += 1
            return "sub-\(subscriptions)"
        }
    }

    private func answer(id: Int, _ result: Any) {
        emit(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func answer(id: Int, code: Int, message: String, data: String) {
        emit(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message, "data": data] as [String: Any]])
    }

    private func emit(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        emit(.text(text))
    }

    private func emit(_ event: WebSocketEvent) {
        locked { delegate }?.didReceive(event: event)
    }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    private final class Observer: WebSocketEngineDelegate {
        func webSocketDidChangeState(
            engine _: WebSocketEngine, from _: WebSocketEngine.State, to _: WebSocketEngine.State
        ) {}
    }
}

private struct QuickReconnection: ReconnectionStrategyProtocol {
    func reconnectAfter(attempt _: Int) -> TimeInterval? { 0.01 }
}

private final class AlwaysReachable: ReachabilityManagerProtocol {
    let isReachable = true
    func add(listener _: ReachabilityListenerDelegate) throws {}
    func remove(listener _: ReachabilityListenerDelegate) {}
}
