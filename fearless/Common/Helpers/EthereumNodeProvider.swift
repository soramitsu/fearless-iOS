import Foundation
import Web3

/// Why an EVM node could not be used for its network.
enum EthereumNodeError: LocalizedError, Equatable {
    /// The node reported another network's chain id.
    case wrongNetwork(expected: BigUInt, reported: BigUInt)
    /// The node's reply to `eth_chainId` was not a chain id.
    case unreadableChainId
    /// The node did not answer a read in time.
    case timeout

    var errorDescription: String? {
        switch self {
        case .wrongNetwork:
            return "The node serves another network. Select another node in network settings."
        case .unreadableChainId:
            return "The node did not report which network it serves."
        case .timeout:
            return "The node did not answer in time."
        }
    }
}

/// Sends a network's EVM requests to one node, and only once the node has reported the network's chain id
/// (`eth_chainId`, asked once). A node serving another network fails every request with
/// `EthereumNodeError.wrongNetwork`, so its balances, fees and nonces are never taken for this network's.
/// Requests made while the node is being asked wait for its answer.
///
/// Every request is answered once, whatever the transport does: the callers resume a continuation with the answer, and
/// a second resume stops the app.
class EthereumNodeProvider: Web3Provider {
    let url: URL

    private let transport: Web3Provider
    private let expectedChainId: BigUInt?
    private let lock = NSLock()
    private var check: ChainIdCheck = .notAsked
    private var askNumber = 0
    private var waiting: [(Error?) -> Void] = []

    private enum ChainIdCheck {
        case notAsked
        case asking
        case matched
        case failed(EthereumNodeError)
    }

    /// - Parameter expectedChainId: the catalog's chain id; with none, requests are sent unchecked.
    init(url: URL, transport: Web3Provider, expectedChainId: BigUInt?) {
        self.url = url
        self.transport = transport
        self.expectedChainId = expectedChainId
    }

    func send<Params, Result>(request: RPCRequest<Params>, response: @escaping Web3ResponseCompletion<Result>) {
        let response = Self.once(response)
        whenNetworkConfirmed { [transport] error in
            if let error {
                response(Web3Response(error: error))
            } else {
                transport.send(request: request, response: response)
            }
        }
    }

    /// Runs `body` once the node has reported the expected chain id, or with the reason it has not.
    func whenNetworkConfirmed(_ body: @escaping (Error?) -> Void) {
        guard let expectedChainId else {
            body(nil)
            return
        }

        lock.lock()
        switch check {
        case .matched:
            lock.unlock()
            body(nil)
        case let .failed(error):
            lock.unlock()
            body(error)
        case .asking:
            waiting.append(body)
            lock.unlock()
        case .notAsked:
            check = .asking
            askNumber += 1
            let number = askNumber
            waiting.append(body)
            lock.unlock()
            askChainId(number: number, expected: expectedChainId)
        }
    }

    /// `answer` for its first call only.
    fileprivate static func once<Answer>(_ answer: @escaping (Answer) -> Void) -> (Answer) -> Void {
        let lock = NSLock()
        var isAnswered = false
        return { value in
            lock.lock()
            let isFirst = !isAnswered
            isAnswered = true
            lock.unlock()
            if isFirst {
                answer(value)
            }
        }
    }

    /// A chain id as the catalog or a node writes it: hexadecimal with `0x`, or decimal.
    static func chainId(fromCatalogId value: String) -> BigUInt? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("0x") {
            let digits = trimmed.dropFirst(2)
            return digits.isEmpty ? nil : BigUInt(digits, radix: 16)
        }
        return trimmed.isEmpty ? nil : BigUInt(trimmed, radix: 10)
    }

    private func askChainId(number: Int, expected: BigUInt) {
        let request = BasicRPCRequest(id: 1, jsonrpc: Web3.jsonrpc, method: "eth_chainId", params: [])
        // The node is kept until it answers: the requests waiting here must all be answered.
        transport.send(request: request) { (response: Web3Response<String>) in
            self.finishCheck(number: number, response: response, expected: expected)
        }
    }

    private func finishCheck(number: Int, response: Web3Response<String>, expected: BigUInt) {
        let outcome: ChainIdCheck
        let error: Error?

        switch response.status {
        case let .success(value):
            if let reported = Self.chainId(fromCatalogId: value) {
                if reported == expected {
                    outcome = .matched
                    error = nil
                } else {
                    let mismatch = EthereumNodeError.wrongNetwork(expected: expected, reported: reported)
                    outcome = .failed(mismatch)
                    error = mismatch
                }
            } else {
                outcome = .failed(.unreadableChainId)
                error = EthereumNodeError.unreadableChainId
            }
        case let .failure(failure):
            // No answer says nothing about the network, so the next request asks again.
            outcome = .notAsked
            error = failure
        }

        lock.lock()
        // The transport may answer this request twice too.
        guard case .asking = check, number == askNumber else {
            lock.unlock()
            return
        }
        check = outcome
        let bodies = waiting
        waiting = []
        lock.unlock()

        bodies.forEach { $0(error) }
    }
}

/// `EthereumNodeProvider` for a WebSocket node, which also takes subscriptions.
final class EthereumBidirectionalNodeProvider: EthereumNodeProvider, Web3BidirectionalProvider {
    private let socket: Web3BidirectionalProvider

    init(url: URL, transport: Web3BidirectionalProvider, expectedChainId: BigUInt?) {
        socket = transport
        super.init(url: url, transport: transport, expectedChainId: expectedChainId)
    }

    func subscribe<Params, Result>(
        request: RPCRequest<Params>,
        response: @escaping Web3ResponseCompletion<String>,
        onEvent: @escaping Web3ResponseCompletion<Result>
    ) {
        let response = Self.once(response)
        whenNetworkConfirmed { [socket] error in
            if let error {
                response(Web3Response(error: error))
            } else {
                socket.subscribe(request: request, response: response, onEvent: onEvent)
            }
        }
    }

    func unsubscribe(subscriptionId: String, completion: @escaping (_ success: Bool) -> Void) {
        socket.unsubscribe(subscriptionId: subscriptionId, completion: Self.once(completion))
    }
}

/// JSON-RPC over one WebSocket to an EVM node.
///
/// web3-swift's `Web3WebSocketProvider` stops the app in three ways, and is not used: it returns from connecting before
/// it has stored the socket that its first request unwraps by force; it answers a request twice when its write fails;
/// and it shuts its event loops down wherever it is released, which is fatal on one of those loops.
///
/// Here a request has one answer: the node's, or a `Failure` when the connection ends or `timeout` passes. It is written
/// to one connection and never again to the next, so a signed transaction leaves once. The first request after a
/// connection ended opens a new one. Subscriptions end with the connection that they were made on.
final class EthereumSocketTransport: Web3BidirectionalProvider {
    /// Never `EthereumNodeError`: a request that failed like this may have reached the node.
    enum Failure: LocalizedError, EthereumTransportFailure {
        case notConnected
        case connectionEnded
        case timeout
        case unreadableAnswer

        var errorDescription: String? {
            switch self {
            case .notConnected: return "The node could not be reached."
            case .connectionEnded: return "The connection to the node ended."
            case .timeout: return "The node did not answer in time."
            case .unreadableAnswer: return "The node's answer could not be read."
            }
        }
    }

    private typealias Reply = (Swift.Result<Data, Failure>) -> Void

    private struct Pending {
        let reply: Reply
        /// Takes the events of the subscription that the answer names.
        let events: Reply?
    }

    private struct Envelope: Decodable {
        struct Params: Decodable {
            let subscription: String
        }

        let id: Int?
        let params: Params?
    }

    private let url: URL
    private let timeout: TimeInterval
    /// The state below is read and written on this queue only.
    private let queue = DispatchQueue(label: "jp.co.soramitsu.fearless.evm.socket")
    /// Callers are answered here: one that waits for another request must not hold that request's answer up.
    private let callers = DispatchQueue(label: "jp.co.soramitsu.fearless.evm.socket.callers", attributes: .concurrent)
    /// Events are reported here, in the order that the node sent them: an old fee must not replace a newer one.
    private let events = DispatchQueue(label: "jp.co.soramitsu.fearless.evm.socket.events")
    private var connection: EthereumSocketConnection?
    private var lastId = 0
    private var pending: [Int: Pending] = [:]
    private var subscriptions: [String: Reply] = [:]

    /// Connects, and returns once a request can be sent.
    /// - Parameter timeout: how long to wait for the connection, and for the answer to each request.
    /// - Throws: `Failure.notConnected`; the pool then takes another node.
    init(url: URL, timeout: TimeInterval = 10) throws {
        self.url = url
        self.timeout = timeout

        let settled = DispatchSemaphore(value: 0)
        let first = queue.sync { connect { settled.signal() } }
        settled.wait()
        guard queue.sync(execute: { first.isOpen }) else {
            throw Failure.notConnected
        }
    }

    deinit {
        guard let connection else {
            return
        }
        queue.async { connection.end() }
    }

    func send<Params, Result>(request: RPCRequest<Params>, response: @escaping Web3ResponseCompletion<Result>) {
        write(request, events: nil) { reply in
            response(Self.answer(reply))
        }
    }

    func subscribe<Params, Result>(
        request: RPCRequest<Params>,
        response: @escaping Web3ResponseCompletion<String>,
        onEvent: @escaping Web3ResponseCompletion<Result>
    ) {
        let events: Reply = { event in
            switch event {
            case let .success(data):
                guard let notification = try? JSONDecoder().decode(RPCEventResponse<Result>.self, from: data) else {
                    onEvent(Web3Response(error: Failure.unreadableAnswer))
                    return
                }
                onEvent(Web3Response(rpcEventResponse: notification))
            case let .failure(error):
                onEvent(Web3Response(error: Web3Response<Result>.Error.subscriptionCancelled(error)))
            }
        }
        write(request, events: events) { reply in
            response(Self.answer(reply))
        }
    }

    /// An event that arrives after this was called is not reported, whatever the node answers.
    func unsubscribe(subscriptionId: String, completion: @escaping (_ success: Bool) -> Void) {
        queue.async { self.subscriptions[subscriptionId] = nil }
        let request = BasicRPCRequest(
            id: 1, jsonrpc: Web3.jsonrpc, method: "eth_unsubscribe", params: [subscriptionId]
        )
        send(request: request) { (response: Web3Response<Bool>) in
            completion(response.result ?? false)
        }
    }

    private static func answer<Result>(_ reply: Swift.Result<Data, Failure>) -> Web3Response<Result> {
        switch reply {
        case let .success(data):
            guard let answer = try? JSONDecoder().decode(RPCResponse<Result>.self, from: data) else {
                return Web3Response(error: Failure.unreadableAnswer)
            }
            return Web3Response(rpcResponse: answer)
        case let .failure(error):
            return Web3Response(error: error)
        }
    }

    private func write<Params>(_ request: RPCRequest<Params>, events: Reply?, reply: @escaping Reply) {
        queue.async {
            self.lastId += 1
            let id = self.lastId
            let numbered = RPCRequest(id: id, jsonrpc: request.jsonrpc, method: request.method, params: request.params)
            guard let body = try? JSONEncoder().encode(numbered) else {
                self.callers.async { reply(.failure(.unreadableAnswer)) }
                return
            }
            let connection = self.connection ?? self.connect()
            self.pending[id] = Pending(reply: reply, events: events)
            // Holds this object, so a request is answered although the app has let the node go.
            self.queue.asyncAfter(deadline: .now() + self.timeout) {
                self.finish(id, .failure(.timeout))
            }
            connection.write(String(decoding: body, as: UTF8.self))
        }
    }

    @discardableResult
    private func connect(settled: @escaping () -> Void = {}) -> EthereumSocketConnection {
        let connection = EthereumSocketConnection(url: url, queue: queue, settled: settled)
        connection.onMessage = { [weak self] in self?.receive($0) }
        connection.onEnd = { [weak self, weak connection] in
            guard let self, let connection, self.connection === connection else {
                return
            }
            self.connectionEnded()
        }
        self.connection = connection
        connection.open(timeout: timeout)
        return connection
    }

    private func connectionEnded() {
        connection = nil
        let unanswered = pending.values.map(\.reply)
        let subscribers = Array(subscriptions.values)
        pending = [:]
        subscriptions = [:]
        unanswered.forEach { reply in
            callers.async { reply(.failure(.connectionEnded)) }
        }
        subscribers.forEach { event in
            events.async { event(.failure(.connectionEnded)) }
        }
    }

    private func receive(_ data: Data) {
        guard let message = try? JSONDecoder().decode(Envelope.self, from: data) else {
            return
        }
        if let id = message.id {
            // On this queue, so the subscription is known before its first event is read.
            if let events = pending[id]?.events,
               let subscription = try? JSONDecoder().decode(RPCResponse<String>.self, from: data).result {
                subscriptions[subscription] = events
            }
            finish(id, .success(data))
        } else if let event = message.params.flatMap({ subscriptions[$0.subscription] }) {
            events.async { event(.success(data)) }
        }
    }

    private func finish(_ id: Int, _ result: Swift.Result<Data, Failure>) {
        guard let request = pending.removeValue(forKey: id) else {
            return
        }
        callers.async { request.reply(result) }
    }
}

/// One WebSocket, used on `queue` only. It ends once, and says so once.
private final class EthereumSocketConnection: NSObject, URLSessionWebSocketDelegate {
    private(set) var isOpen = false
    var onMessage: ((Data) -> Void)?
    var onEnd: (() -> Void)?

    private let url: URL
    private let queue: DispatchQueue
    private var settled: (() -> Void)?
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?

    /// - Parameter settled: called once, when the connection is open or never will be.
    init(url: URL, queue: DispatchQueue, settled: @escaping () -> Void) {
        self.url = url
        self.queue = queue
        self.settled = settled
    }

    func open(timeout: TimeInterval) {
        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.underlyingQueue = queue
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        // Otherwise a minute without a block ends the connection and its subscriptions.
        configuration.timeoutIntervalForRequest = 24 * 60 * 60
        // The session holds its delegate until it is invalidated, which `end` does.
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = 16 * 1024 * 1024
        self.session = session
        self.task = task
        task.resume()
        receive()
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, !self.isOpen else {
                return
            }
            self.end()
        }
    }

    func write(_ text: String) {
        task?.send(.string(text)) { [weak self] error in
            if error != nil {
                self?.end()
            }
        }
    }

    func end() {
        guard let session, let task else {
            return
        }
        self.session = nil
        self.task = nil
        isOpen = false
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
        let onEnd = onEnd
        self.onEnd = nil
        onMessage = nil
        onEnd?()
        settle()
    }

    private func settle() {
        let settled = settled
        self.settled = nil
        settled?()
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case let .success(.string(text)):
                self.onMessage?(Data(text.utf8))
            case let .success(.data(data)):
                self.onMessage?(data)
            case .success:
                break
            case .failure:
                self.end()
            }
            self.receive()
        }
    }

    func urlSession(_: URLSession, webSocketTask _: URLSessionWebSocketTask, didOpenWithProtocol _: String?) {
        isOpen = task != nil
        settle()
    }

    func urlSession(
        _: URLSession,
        webSocketTask _: URLSessionWebSocketTask,
        didCloseWith _: URLSessionWebSocketTask.CloseCode,
        reason _: Data?
    ) {
        end()
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError _: Error?) {
        end()
    }
}

/// Whether a failed EVM read says the node is unusable rather than answering for the chain: no connection, an HTTP
/// error, a reply that is not JSON-RPC, a JSON-RPC error, no answer in time, or another network. A reverted or
/// undecodable call is the chain's answer about that contract, and every other node would give it too.
enum EthereumNodeFailure {
    static func isNodeFailure(_ error: Error) -> Bool {
        switch error {
        case is EthereumNodeError:
            return true
        case let rpcError as EthereumRPCErrorObject:
            return !rpcError.isRevert
        case is EthereumTransportFailure:
            return true
        default:
            return false
        }
    }
}

/// A request that failed on its way to or from the node (`Web3Response.Error`): refused, an HTTP error status,
/// a dropped socket, a reply that is not JSON-RPC.
protocol EthereumTransportFailure: Error {}

extension Web3Response.Error: EthereumTransportFailure {}

/// A JSON-RPC error object a node answered with.
protocol EthereumRPCErrorObject: Error {
    var rpcCode: Int { get }
    var rpcMessage: String { get }
}

extension EthereumRPCErrorObject {
    /// EIP-1474's code 3, or the "execution reverted" message Geth, Erigon and Besu answer with.
    var isRevert: Bool {
        rpcCode == 3 || rpcMessage.range(of: "revert", options: .caseInsensitive) != nil
    }
}

extension RPCResponse.Error: EthereumRPCErrorObject {
    var rpcCode: Int { code }
    var rpcMessage: String { message }
}
