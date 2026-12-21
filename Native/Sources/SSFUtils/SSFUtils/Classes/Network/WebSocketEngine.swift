import Foundation
import SSFModels
import Starscream

public protocol WebSocketConnectionProtocol: WebSocketClient {
    var callbackQueue: DispatchQueue { get }
    var delegate: WebSocketDelegate? { get set }

    func forceDisconnect()
}

extension WebSocket: WebSocketConnectionProtocol {}

public protocol WebSocketEngineDelegate: AnyObject {
    func webSocketDidChangeState(
        engine: WebSocketEngine,
        from oldState: WebSocketEngine.State,
        to newState: WebSocketEngine.State
    )

    /// The first successfully decoded reply to a request on this socket.
    func webSocketDidReceiveFirstResponse(engine: WebSocketEngine)
}

public extension WebSocketEngineDelegate {
    func webSocketDidReceiveFirstResponse(engine _: WebSocketEngine) {}
}

public final class WebSocketEngine {
    public static let sharedProcessingQueue =
        DispatchQueue(label: "jp.co.soramitsu.fearless.ws.processing")

    public enum State {
        case notConnected
        case connecting(attempt: Int)
        case waitingReconnection(attempt: Int)
        case connected
        case notReachable
    }

    public var connection: WebSocketConnectionProtocol
    // Internal fixture seam for source/app integration tests. Shipping callers
    // cannot override transport qualification; nil always creates fresh TCP.
    var replacementConnectionFactory: ((URLRequest) -> WebSocket)?
    public let version: String
    public let logger: SDKLoggerProtocol?
    public let reachabilityManager: ReachabilityManagerProtocol?
    public let completionQueue: DispatchQueue
    private let stateCallbackQueue: DispatchQueue
    private var stateRevision: UInt64 = 0
    public let pingInterval: TimeInterval
    private var receivedRPCResponse = false
    private var connectionAttempt = 0
    private var connectedAt: TimeInterval = 0
    private var subscriptionRejections = 0

    public var hasReceivedRPCResponse: Bool {
        mutex.lock()
        defer { mutex.unlock() }
        return receivedRPCResponse
    }

    public private(set) var state: State = .notConnected {
        didSet {
            stateRevision &+= 1
            receivedRPCResponse = false
            if case let .connecting(attempt) = state { connectionAttempt = attempt }
            if case .connected = state { connectedAt = ProcessInfo.processInfo.systemUptime }
            let newState = state
            notifyDelegate { engine, delegate in
                delegate.webSocketDidChangeState(engine: engine, from: oldValue, to: newState)
            }
        }
    }

    // Both events use the same ordered callback queue. A delegate may replace
    // the URL or enqueue work, so never call it under the request mutex.
    private func notifyDelegate(_ callback: @escaping (WebSocketEngine, WebSocketEngineDelegate) -> Void) {
        guard let delegate else { return }
        let revision = stateRevision
        stateCallbackQueue.async { [weak self, weak delegate] in
            guard let self, let delegate else { return }
            self.mutex.lock()
            let current = self.stateRevision == revision && self.delegate === delegate
            self.mutex.unlock()
            guard current else { return }
            callback(self, delegate)
        }
    }

    private func confirmResponse(version: String) {
        guard case .connected = state, version == self.version, !receivedRPCResponse else { return }
        receivedRPCResponse = true
        notifyDelegate { engine, delegate in
            delegate.webSocketDidReceiveFirstResponse(engine: engine)
        }
    }

    let mutex = NSLock()

    private let jsonEncoder = JSONEncoder()
    private let jsonDecoder = JSONDecoder()
    private let reconnectionStrategy: ReconnectionStrategyProtocol?
    private var observingReachability = false
    private var healthMonitor = NodeHealthMonitor()

    private(set) lazy var reconnectionScheduler: SchedulerProtocol = {
        let scheduler = Scheduler(with: self, callbackQueue: connection.callbackQueue)
        return scheduler
    }()

    private(set) lazy var pingScheduler: SchedulerProtocol = {
        let scheduler = Scheduler(with: self, callbackQueue: connection.callbackQueue)
        return scheduler
    }()

    private(set) var pendingRequests: [JSONRPCRequest] = []
    private(set) var inProgressRequests: [UInt16: JSONRPCRequest] = [:]
    private struct GuardedRequest {
        let generation: UUID
        let write: AuthorizedWrite
    }
    private var guardedRequests: [UInt16: GuardedRequest] = [:]
    private(set) var subscriptions: [UInt16: JSONRPCSubscribing] = [:]
    private var reservedRequestIds = Set<UInt16>()
    private(set) var unknownResponsesByRemoteId: [String: [Data]] = [:]

    public weak var delegate: WebSocketEngineDelegate?
    public var url: URL?
    public var connectionName: String?

    public init(
        connectionName: String?,
        url: URL,
        reachabilityManager: ReachabilityManagerProtocol? = ReachabilityManager.shared,
        reconnectionStrategy: ReconnectionStrategyProtocol? = ExponentialReconnection(),
        version: String = "2.0",
        processingQueue: DispatchQueue? = nil,
        autoconnect: Bool = true,
        connectionTimeout: TimeInterval = 10.0,
        pingInterval: TimeInterval = 30,
        logger: SDKLoggerProtocol? = nil
    ) {
        self.connectionName = connectionName
        self.url = url
        self.version = version
        self.logger = logger
        self.reconnectionStrategy = reconnectionStrategy
        self.reachabilityManager = reachabilityManager
        let callbackQueue = processingQueue ?? Self.sharedProcessingQueue
        completionQueue = callbackQueue
        stateCallbackQueue = DispatchQueue(label: "jp.co.soramitsu.fearless.ws.state", target: callbackQueue)
        self.pingInterval = pingInterval

        let request = URLRequest(url: url, timeoutInterval: connectionTimeout)

        let engine = WSEngine(transport: TCPTransport(), certPinner: FoundationSecurity())

        let connection = WebSocket(request: request, engine: engine)
        self.connection = connection

        connection.delegate = self

        connection.callbackQueue = processingQueue ?? Self.sharedProcessingQueue

        subscribeToReachabilityStatus()

        if autoconnect {
            connectIfNeeded()
        }
    }

    deinit {
        clearReachabilitySubscription()

        disconnectIfNeeded()
    }

    public func connectIfNeeded() {
        connectIfNeeded(retryImmediately: false)
    }

    public func retryNow() {
        connectIfNeeded(retryImmediately: true)
    }

    private func connectIfNeeded(retryImmediately: Bool) {
        mutex.lock()
        defer { mutex.unlock() }

        switch state {
        case let .waitingReconnection(attempt) where retryImmediately:
            // Keep the attempt count used for URL rotation. A timer callback
            // already queued before cancellation cannot consume a later retry.
            reconnectionScheduler.cancel()
            reconnectionScheduler = Scheduler(with: self, callbackQueue: connection.callbackQueue)
            startConnecting(attempt)
        case .notConnected:
            startConnecting(0)
        case .notReachable where !isOffline:
            startConnecting(0)
        default:
            break
        }
    }

    public func disconnectIfNeeded() {
        mutex.lock()
        cancelPendingGuardedRequests()

        switch state {
        case .connected:
            state = .notConnected

            let cancelledRequests = resetInProgress()

            connection.disconnect(closeCode: CloseCode.goingAway.rawValue)

            notify(
                requests: cancelledRequests,
                error: JSONRPCEngineError.clientCancelled
            )

            pingScheduler.cancel()

            logger?.debug("Did start disconnect from socket")
        case .connecting:
            state = .notConnected

            connection.disconnect()

            logger?.debug("Cancel socket connection")

        case .waitingReconnection:
            state = .notConnected
            logger?.debug("Cancel reconnection scheduler due to disconnection")
            reconnectionScheduler.cancel()
        case .notReachable:
            state = .notConnected
            reconnectionScheduler.cancel()
            connection.disconnect()
        default:
            logger?.debug("Already disconnected from socket")
        }

        mutex.unlock()
    }

    public func cancelQueuedRequest(_ identifier: UInt16) -> Bool {
        mutex.lock()
        defer { mutex.unlock() }
        guard let index = pendingRequests.firstIndex(where: { $0.requestId == identifier }),
              !pendingRequests[index].options.resendOnReconnect else { return false }
        pendingRequests.remove(at: index)
        return true
    }

    /// Stops a subscription's updates and ends it on the node. The handler is
    /// removed at once; a subscription still waiting for its remote ID is ended
    /// as soon as that ID arrives, and one whose request was never sent is
    /// dropped. Throws only when the unsubscribe request cannot be prepared.
    public func unsubsribe(_ identifier: UInt16) throws {
        mutex.lock()
        defer { mutex.unlock() }
        try processUnsubscriptionLocked(identifier)
    }
}

// MARK: Internal

extension WebSocketEngine {
    func changeState(_ newState: State) {
        state = newState
    }

    func subscribeToReachabilityStatus() {
        guard let reachabilityManager else { return }
        do {
            try reachabilityManager.add(listener: self)
            observingReachability = true
        } catch {
            logger?.warning("Failed to subscribe to reachability changes")
        }
    }

    // An unavailable notifier cannot wake an offline engine. Let the socket's
    // own retry policy handle that case, including on the very first attempt.
    private var isOffline: Bool {
        observingReachability && reachabilityManager?.isReachable == false
    }

    func clearReachabilitySubscription() {
        reachabilityManager?.remove(listener: self)
    }

    func updateConnectionForRequest(_ request: JSONRPCRequest) {
        switch state {
        case .connected:
            send(request: request)
        case .connecting, .waitingReconnection, .notReachable:
            // Incoming traffic must not cancel backoff or reset the retry
            // count that drives the connection pool's URL rotation.
            pendingRequests.append(request)
        case .notConnected:
            pendingRequests.append(request)

            startConnecting(0)
        }
    }

    func send(request: JSONRPCRequest) {
        inProgressRequests[request.requestId] = request
        guard let authorization = request.options.writeAuthorization else {
            if request.options.resendOnReconnect, subscriptions[request.requestId] != nil,
               let startup = SubscriptionStartup(
                    data: request.data, deadline: healthMonitor.tickCount + 3
               ) {
                // Keep the expected notification method even after the first snapshot.
                healthMonitor.walletMethods[request.requestId] = startup.method
                if pingInterval > 0 { healthMonitor.startups[request.requestId] = startup }
            }
            connection.write(stringData: request.data, completion: nil)
            return
        }
        let generation = UUID()
        let write = connection.write(stringData: request.data,
                                     authorization: RPCWriteAuthorization(authorization),
                                     callbackQueue: completionQueue) { [weak self] result in
            guard let self = self else { return }
            self.mutex.lock()
            defer { self.mutex.unlock() }
            // A delayed old transport callback cannot cancel a reused UInt16 ID.
            guard self.guardedRequests[request.requestId]?.generation == generation else { return }
            if case .failure(let error) = result {
                self.guardedRequests.removeValue(forKey: request.requestId)
                if let request = self.inProgressRequests.removeValue(forKey: request.requestId) {
                    let resolved: Error = (error as? AuthorizedWriteError) == .outcomeUnknown
                        ? JSONRPCEngineError.submissionOutcomeUnknown : error
                    self.notify(requests: [request], error: resolved)
                    self.processSubscriptionError(request.requestId, error: resolved, shouldUnsubscribe: true)
                }
            }
            // Keep successful transport handles until the RPC result. Accepted
            // bytes without a terminal response remain an unknown transaction.
        }
        guardedRequests[request.requestId] = GuardedRequest(generation: generation, write: write)
    }

    private func cancelGuardedRequest(_ identifier: UInt16) -> JSONRPCEngineError? {
        guard let guarded = guardedRequests.removeValue(forKey: identifier) else { return nil }
        return guarded.write.cancel() == .notHandedOff ? .requestNotSent : .submissionOutcomeUnknown
    }

    func cancelPendingGuardedRequests() {
        let cancelled = pendingRequests.filter { $0.options.writeAuthorization != nil }
        pendingRequests.removeAll { $0.options.writeAuthorization != nil }
        notify(requests: cancelled, error: JSONRPCEngineError.requestNotSent)
        for request in cancelled {
            processSubscriptionError(request.requestId, error: JSONRPCEngineError.requestNotSent, shouldUnsubscribe: true)
        }
    }

    func sendAllPendingRequests() {
        let currentPendings = pendingRequests
        pendingRequests = []

        for pending in currentPendings {
            logger?.debug("Sending request with id: \(pending.requestId)")
            if pending.options.writeAuthorization == nil {
                logger?.debug("\(String(data: pending.data, encoding: .utf8)!)")
            }
            send(request: pending)
        }
    }

    func resetInProgress() -> [JSONRPCRequest] {
        // Probe results and remote subscription IDs belong to this socket.
        healthMonitor = NodeHealthMonitor()
        unknownResponsesByRemoteId.removeAll()
        let guarded = inProgressRequests.values.filter { $0.options.writeAuthorization != nil }
        for request in guarded {
            let error = cancelGuardedRequest(request.requestId) ?? .submissionOutcomeUnknown
            inProgressRequests.removeValue(forKey: request.requestId)
            notify(requests: [request], error: error)
            processSubscriptionError(request.requestId, error: error, shouldUnsubscribe: true)
        }
        // A watched extrinsic whose subscription ID never came: nothing asks for it again, so its watcher is told.
        for request in inProgressRequests.values where !request.options.resendOnReconnect {
            processSubscriptionError(request.requestId, error: JSONRPCEngineError.remoteCancelled, shouldUnsubscribe: true)
        }
        let idempotentRequests: [JSONRPCRequest] = inProgressRequests.compactMap {
            $1.options.resendOnReconnect ? $1 : nil
        }

        let notifiableRequests = inProgressRequests.compactMap {
            !$1.options.resendOnReconnect && $1.responseHandler != nil ? $1 : nil
        }

        pendingRequests.append(contentsOf: idempotentRequests)
        inProgressRequests = [:]

        rescheduleActiveSubscriptions()

        return notifiableRequests
    }
    
    func rescheduleActiveSubscriptions() {
        let guarded = subscriptions.values.filter { $0.requestOptions.writeAuthorization != nil }
        for subscription in guarded {
            processSubscriptionError(subscription.requestId, error: JSONRPCEngineError.submissionOutcomeUnknown, shouldUnsubscribe: true)
        }
        let endedSubscriptions = subscriptions.values.filter { $0.remoteId != nil }
        // The watch ended with its socket. One that may not be re-sent (an `author_submitAndWatchExtrinsic` would
        // submit the extrinsic again) or was added without a request of its own cannot be opened again.
        let activeSubscriptions = endedSubscriptions.filter {
            $0.requestOptions.resendOnReconnect && !$0.requestData.isEmpty
        }
        for subscription in endedSubscriptions
            where !subscription.requestOptions.resendOnReconnect || subscription.requestData.isEmpty {
            processSubscriptionError(subscription.requestId, error: JSONRPCEngineError.remoteCancelled, shouldUnsubscribe: true)
        }

        for subscription in activeSubscriptions {
            subscription.remoteId = nil
        }

        let subscriptionRequests: [JSONRPCRequest] = activeSubscriptions.enumerated().map {
            JSONRPCRequest(
                requestId: $1.requestId,
                data: $1.requestData,
                options: $1.requestOptions,
                responseHandler: nil
            )
        }

        pendingRequests.append(contentsOf: subscriptionRequests)
    }

    func process(data: Data) {
        do {
            let response = try jsonDecoder.decode(JSONRPCBasicData.self, from: data)

            if let identifier = response.identifier {
                if let error = response.error {
                    completeRequestForRemoteId(
                        identifier,
                        error: error
                    )
                } else {
                    completeRequestForRemoteId(
                        identifier,
                        data: data
                    )
                }
            } else {
                try processSubscriptionUpdate(data)
            }
        } catch {
            if let stringData = String(data: data, encoding: .utf8) {
                logger?.error("Can't parse data: \(stringData)")
            } else {
                logger?.error("Can't parse data")
            }
        }
    }

    public func addSubscription(_ subscription: JSONRPCSubscribing) {
        mutex.lock()
        let accepted = addSubscriptionLocked(subscription)
        mutex.unlock()
        if !accepted {
            completionQueue.async {
                subscription.handle(error: JSONRPCEngineError.unknownError, unsubscribed: true)
            }
        }
    }

    // subscribe() already owns mutex while preparing and registering its RPC.
    // Public manual watchers reserve an ID before constructing a subscription.
    @discardableResult
    func addSubscriptionLocked(_ subscription: JSONRPCSubscribing) -> Bool {
        let identifier = subscription.requestId
        guard identifier != 0 else { return false }
        if let existing = subscriptions[identifier] { return existing === subscription }
        guard inProgressRequests[identifier] == nil,
              !pendingRequests.contains(where: { $0.requestId == identifier }) else { return false }
        reservedRequestIds.remove(identifier)
        subscriptions[identifier] = subscription
        return true
    }

    func prepareRequest<P: Codable, T: Decodable>(
        method: String,
        params: P?,
        options: JSONRPCOptions,
        completion closure: ((Result<T, Error>) -> Void)?
    )
        throws -> JSONRPCRequest
    {
        // A second copy of an extrinsic can be refused after the first was taken, and the refusal would read as the
        // first one's. Whatever the caller asked for, no `author_*` request is written twice.
        let options = method.hasPrefix("author_") && options.resendOnReconnect
            ? JSONRPCOptions(resendOnReconnect: false)
            : options
        let data: Data

        let requestId = generateRequestIdLocked()
        // Zero is reserved for exhaustion; never encode an identifier that
        // could settle or cancel another active request/subscription.
        guard requestId != 0 else { throw JSONRPCEngineError.unknownError }

        if let params = params {
            let info = JSONRPCInfo(
                identifier: requestId,
                jsonrpc: version,
                method: method,
                params: params
            )

            data = try jsonEncoder.encode(info)
        } else {
            let info = JSONRPCInfo(
                identifier: requestId,
                jsonrpc: version,
                method: method,
                params: [String]()
            )

            data = try jsonEncoder.encode(info)
        }

        let handler: JSONRPCResponseHandling?

        if let completionClosure = closure {
            handler = JSONRPCResponseHandler(completionClosure: completionClosure)
        } else {
            handler = nil
        }

        let request = JSONRPCRequest(
            requestId: requestId,
            data: data,
            options: options,
            responseHandler: handler
        )

        return request
    }

    public func generateRequestId() -> UInt16 {
        mutex.lock()
        defer { mutex.unlock() }
        let identifier = generateRequestIdLocked()
        if identifier != 0 { reservedRequestIds.insert(identifier) }
        return identifier
    }

    // Internal request preparation already owns mutex; public callers use the
    // synchronized wrapper above without recursively acquiring NSLock.
    private func generateRequestIdLocked() -> UInt16 {
        let items = pendingRequests.map(\.requestId) + inProgressRequests.map(\.key) + subscriptions.map(\.key)
        let existingIds = Set(items).union(reservedRequestIds)
        let start = Int((1 ... UInt16.max).randomElement() ?? 1)
        // Bound the search even if an endpoint retains the whole ID space.
        // Recursive random retries could exhaust the stack for a dense pool.
        for offset in 0 ..< Int(UInt16.max) {
            let candidate = UInt16((start - 1 + offset) % Int(UInt16.max) + 1)
            if !existingIds.contains(candidate) { return candidate }
        }
        return 0
    }

    func cancelRequestForLocalId(_ identifier: UInt16) {
        if let subscription = subscriptions[identifier], subscription.remoteId == nil,
           subscription.requestOptions.writeAuthorization == nil {
            // A late acknowledgement must end the remote stream, without a
            // startup deadline or a reconnect replay for the cancelled ID.
            try? processUnsubscriptionLocked(identifier)
            return
        }

        if let index = pendingRequests.firstIndex(where: { $0.requestId == identifier }) {
            let request = pendingRequests.remove(at: index)

            notify(
                requests: [request],
                error: request.options.resendOnReconnect ? JSONRPCEngineError.clientCancelled : JSONRPCEngineError.requestNotSent
            )
            if request.options.writeAuthorization != nil {
                processSubscriptionError(identifier, error: JSONRPCEngineError.requestNotSent, shouldUnsubscribe: true)
            }
        } else if let request = inProgressRequests.removeValue(forKey: identifier) {
            let error = cancelGuardedRequest(identifier) ?? JSONRPCEngineError.clientCancelled
            notify(requests: [request], error: error)
            if request.options.writeAuthorization != nil {
                processSubscriptionError(identifier, error: error, shouldUnsubscribe: true)
            }
        }
    }

    func completeRequestForRemoteId(_ identifier: UInt16, data: Data) {
        if cancelGuardedRequest(identifier) == .requestNotSent {
            if let request = inProgressRequests.removeValue(forKey: identifier) {
                notify(requests: [request], error: JSONRPCEngineError.requestNotSent)
            }
            processSubscriptionError(identifier, error: JSONRPCEngineError.requestNotSent, shouldUnsubscribe: true)
            return
        }
        let request = inProgressRequests.removeValue(forKey: identifier)
        if let request {
            notify(request: request, data: data)
        }

        if subscriptions[identifier] != nil {
            processSubscriptionResponse(identifier, data: data, wasRequested: request != nil)
        }
    }

    func processSubscriptionResponse(_ identifier: UInt16, data: Data, wasRequested: Bool) {
        do {
            let response = try jsonDecoder.decode(JSONRPCData<String>.self, from: data)
            subscriptions[identifier]?.remoteId = response.result
            if wasRequested {
                confirmResponse(version: response.jsonrpc)
                if healthMonitor.startups[identifier]?.needsSnapshot == false {
                    healthMonitor.startups.removeValue(forKey: identifier)
                }
                if let subscription = subscriptions[identifier],
                   subscription.requestOptions.writeAuthorization == nil,
                   let request = try? jsonDecoder.decode(SubscriptionRequestMethod.self, from: subscription.requestData),
                   request.method == "chain_subscribeFinalizedHeads" {
                    healthMonitor.headsWithoutPush[identifier] = []
                }
            }

            if let postponed = unknownResponsesByRemoteId[response.result] {
                for data in postponed {
                    try processSubscriptionUpdate(data)
                }

                unknownResponsesByRemoteId[response.result] = nil
            }

            logger?.debug("Did receive subscription id: \(response.result)")
        } catch {
            processSubscriptionError(identifier, error: error, shouldUnsubscribe: true)

            if let responseString = String(data: data, encoding: .utf8) {
                logger?.error("Did fail to parse subscription data: \(responseString)")
            } else {
                logger?.error("Did fail to parse subscription data")
            }
        }
    }

    func processSubscriptionUpdate(_ data: Data) throws {
        let basicResponse = try jsonDecoder.decode(
            JSONRPCSubscriptionBasicUpdate.self,
            from: data
        )
        let remoteId = basicResponse.params.subscription

        if let (identifier, subscription) = subscriptions
            .first(where: { $1.remoteId == remoteId })
        {
            logger?.debug("Did receive update for subscription: \(remoteId)")

            let isFinalityUpdate = basicResponse.method == "chain_finalizedHead" &&
                basicResponse.jsonrpc == version && healthMonitor.headsWithoutPush[identifier] != nil
            let walletMethod = healthMonitor.walletMethods[identifier]
            if let walletMethod {
                guard basicResponse.method == walletMethod, basicResponse.jsonrpc == version else { return }
            }
            let isInitialUpdate = healthMonitor.startups[identifier] != nil
            let revision = stateRevision
            completionQueue.async { [weak self] in
                // A cancelled watch or a new socket may reuse the same IDs while
                // this callback waits. Never call application code under the lock.
                if walletMethod != nil {
                    guard let self else { return }
                    self.mutex.lock()
                    let current = self.stateRevision == revision && self.subscriptions[identifier] === subscription &&
                        subscription.remoteId == remoteId
                    self.mutex.unlock()
                    guard current else { return }
                }
                do {
                    try subscription.handle(data: data)
                } catch {
                    return
                }
                guard isFinalityUpdate || isInitialUpdate, let self else { return }
                let keys = isInitialUpdate && walletMethod == "state_storage"
                    ? SubscriptionStartup.updatedKeys(in: data) : []
                self.mutex.lock()
                defer { self.mutex.unlock() }
                guard self.stateRevision == revision, self.subscriptions[identifier] === subscription else { return }
                if isFinalityUpdate {
                    self.healthMonitor.headsWithoutPush[identifier]?.removeAll()
                } else {
                    self.healthMonitor.startups[identifier]?.keys.subtract(keys)
                    if self.healthMonitor.startups[identifier]?.keys.isEmpty == true {
                        self.healthMonitor.startups.removeValue(forKey: identifier)
                    }
                }
            }
        } else {
            logger?.warning("No handler for subscription: \(remoteId)")
            if unknownResponsesByRemoteId[remoteId] == nil {
                unknownResponsesByRemoteId[remoteId] = []
            }

            unknownResponsesByRemoteId[remoteId]?.append(data)
        }
    }

    func completeRequestForRemoteId(_ identifier: UInt16, error: Error) {
        // A provider may disable subscriptions or be temporarily overloaded.
        // Keep the original read-only request in flight for normal recovery.
        // Invalid client requests and repeated rejections remain terminal.
        if let rpcError = error as? JSONRPCError, ![-32700, -32600, -32602].contains(rpcError.code),
           reconnectionStrategy != nil, subscriptionRejections < 2,
           healthMonitor.startups[identifier] != nil,
           let request = inProgressRequests[identifier], request.options.writeAuthorization == nil {
            subscriptionRejections += 1
            recoverUnhealthyNode("wallet subscription rejected")
            return
        }

        if cancelGuardedRequest(identifier) == .requestNotSent {
            if let request = inProgressRequests.removeValue(forKey: identifier) {
                notify(requests: [request], error: JSONRPCEngineError.requestNotSent)
            }
            processSubscriptionError(identifier, error: JSONRPCEngineError.requestNotSent, shouldUnsubscribe: true)
            return
        }
        if let request = inProgressRequests.removeValue(forKey: identifier) {
            notify(requests: [request], error: error)
        }

        if subscriptions[identifier] != nil {
            processSubscriptionError(identifier, error: error, shouldUnsubscribe: true)
        }
    }

    func processSubscriptionError(_ identifier: UInt16, error: Error, shouldUnsubscribe: Bool) {
        if let subscription = subscriptions[identifier] {
            if shouldUnsubscribe {
                subscriptions.removeValue(forKey: identifier)
                healthMonitor.headsWithoutPush.removeValue(forKey: identifier)
                healthMonitor.walletMethods.removeValue(forKey: identifier)
                healthMonitor.startups.removeValue(forKey: identifier)
            }

            connection.callbackQueue.async {
                subscription.handle(error: error, unsubscribed: shouldUnsubscribe)
            }
        }
    }

    func notify(request: JSONRPCRequest, data: Data) {
        let revision = stateRevision
        let shouldConfirm = !receivedRPCResponse
        completionQueue.async { [weak self] in
            guard shouldConfirm, let handler = request.responseHandler as? JSONRPCResponseConfirming else {
                request.responseHandler?.handle(data: data)
                return
            }
            handler.handle(data: data) { version in
                guard let self else { return }
                self.mutex.lock()
                defer { self.mutex.unlock() }
                guard self.stateRevision == revision else { return }
                self.confirmResponse(version: version)
            }
        }
    }

    func notify(requests: [JSONRPCRequest], error: Error) {
        guard !requests.isEmpty else {
            return
        }

        completionQueue.async {
            for request in requests {
                request.responseHandler?.handle(error: error)
            }
        }
    }

    func scheduleReconnectionOrDisconnect(_ attempt: Int, after error: Error? = nil) {
        cancelPendingGuardedRequests()
        if isOffline {
            state = .notReachable
        } else if let reconnectionStrategy = reconnectionStrategy,
                  let requestedDelay = reconnectionStrategy.reconnectAfter(attempt: attempt - 1)
        {
            let nextDelay = reconnectionStrategy is ExponentialReconnection ? min(30, requestedDelay) : requestedDelay
            state = .waitingReconnection(attempt: attempt)

            logger?.debug("Schedule reconnection with attempt \(attempt) and delay \(nextDelay)")

            reconnectionScheduler.notifyAfter(nextDelay)
        } else {
            state = .notConnected

            // notify pendings about error because there is no chance to reconnect

            let requests = pendingRequests
            pendingRequests = []

            for request in requests {
                // One that is never re-sent is queued only until its first write, so its bytes never left.
                let requestError = request.options.resendOnReconnect
                    ? error ?? JSONRPCEngineError.unknownError
                    : JSONRPCEngineError.requestNotSent
                notify(requests: [request], error: requestError)
                processSubscriptionError(request.requestId, error: requestError, shouldUnsubscribe: true)
            }
        }
    }

    func schedulePingIfNeeded() {
        guard pingInterval > 0.0, case .connected = state else {
            return
        }

        logger?.debug("Schedule socket ping")

        pingScheduler.notifyAfter(pingInterval)
    }

    // Called with the request mutex held. A tick checks the previous pair
    // before sending another, even if the socket never answers any RPC.
    func sendPing() {
        guard pingInterval > 0, case .connected = state else { return }
        switch healthMonitor.tick(interval: pingInterval) {
        case .probe:
            // Report a valid reply immediately, but an endpoint that answers
            // once and drops every socket must still reach the next URL.
            if healthMonitor.stable && receivedRPCResponse {
                connectionAttempt = 0
                subscriptionRejections = 0
            }
            sendProbe(RPCMethod.helthCheck, into: \.health)
            sendProbe(RPCMethod.getFinalizedBlockHash, into: \.finalizedHead)
        case .wait:
            break
        case let .recover(reason):
            recoverUnhealthyNode(reason)
        }
    }

    private func recoverUnhealthyNode(_ reason: String) {
        logger?.warning("Recovering unhealthy RPC connection: \(reason)")
        // The pool rotates at this threshold. With one endpoint, the same
        // bounded retry policy still opens a fresh transport.
        recoverConnection(after: .timeout, attempt: NetworkConstants.websocketReconnectAttemptsLimit + 1)
    }

    private func sendProbe<T: Decodable>(
        _ method: String,
        into result: WritableKeyPath<NodeHealthMonitor, Result<T, Error>?>
    ) {
        let revision = stateRevision
        do {
            let request = try prepareRequest(
                method: method,
                params: [String](),
                options: JSONRPCOptions(resendOnReconnect: false)
            ) { [weak self] (response: Result<T, Error>) in
                guard let self else { return }
                self.mutex.lock()
                defer { self.mutex.unlock() }
                guard self.stateRevision == revision else { return }
                self.healthMonitor[keyPath: result] = response
                if method == RPCMethod.getFinalizedBlockHash, self.healthMonitor.hasSilentFinalityStream() {
                    self.recoverUnhealthyNode("finalized head advanced twice without a subscription update")
                }
            }
            send(request: request)
        } catch {
            healthMonitor[keyPath: result] = .failure(error)
        }
    }

    func recoverConnection(after error: JSONRPCEngineError, attempt: Int? = nil) {
        pingScheduler.cancel()
        let cancelled = resetInProgress()
        connection.forceDisconnect()
        if pingInterval <= 0, receivedRPCResponse, ProcessInfo.processInfo.systemUptime - connectedAt >= 30 {
            connectionAttempt = 0
        }
        scheduleReconnectionOrDisconnect(attempt ?? connectionAttempt + 1, after: error)
        notify(requests: cancelled, error: error)
    }

    func startConnecting(_ attempt: Int) {
        logger?.debug("Start connecting with attempt: \(attempt)")

        if isOffline {
            state = .notReachable
            return
        }

        state = .connecting(attempt: attempt)
        connection.connect()
    }

    // MARK: Unsubscription

    private func processUnsubscriptionLocked(_ identifier: UInt16) throws {
        // The handler goes at once, whatever the node answers later.
        guard let subscription = subscriptions.removeValue(forKey: identifier) else {
            return
        }
        healthMonitor.headsWithoutPush.removeValue(forKey: identifier)
        healthMonitor.walletMethods.removeValue(forKey: identifier)
        healthMonitor.startups.removeValue(forKey: identifier)

        let method = Self.unsubscriptionMethod(forSubscriptionRequest: subscription.requestData)

        if let remoteId = subscription.remoteId {
            unknownResponsesByRemoteId[remoteId] = nil

            guard let method = method else {
                // A watcher added without its subscribe request, for example
                // an extrinsic status stream that the node ends by itself.
                logger?.debug("Removed subscription \(identifier) without a remote unsubscribe")
                return
            }

            try sendUnsubscriptionLocked(method: method, remoteId: remoteId)
            return
        }

        // No remote ID yet: the subscribe request is queued or unanswered.
        if let index = pendingRequests.firstIndex(where: { $0.requestId == identifier }),
           pendingRequests[index].options.writeAuthorization == nil {
            // Never sent, so the node has nothing to end.
            pendingRequests.remove(at: index)
            return
        }

        if let method = method {
            unsubscribeOnRemoteIdLocked(identifier, method: method)
        }
    }

    /// Gives an unanswered subscribe request a handler that ends the remote
    /// subscription it creates. A guarded request stays queued: unsubscribing
    /// stops watching a write but never withdraws it.
    private func unsubscribeOnRemoteIdLocked(_ identifier: UInt16, method: String) {
        let handler = RemoteSubscriptionIdHandler { [weak self] remoteId in
            self?.sendUnsubscription(method: method, remoteId: remoteId)
        }

        if let index = pendingRequests.firstIndex(where: { $0.requestId == identifier }) {
            let request = pendingRequests[index]
            pendingRequests[index] = JSONRPCRequest(
                requestId: request.requestId,
                data: request.data,
                options: request.options,
                responseHandler: handler
            )
        } else if let request = inProgressRequests[identifier] {
            // The remote subscription ends with its socket, so a reconnect
            // must not resend the request.
            let options = request.options.writeAuthorization == nil
                ? JSONRPCOptions(resendOnReconnect: false)
                : request.options
            inProgressRequests[identifier] = JSONRPCRequest(
                requestId: request.requestId,
                data: request.data,
                options: options,
                responseHandler: handler
            )
        }
    }

    private func sendUnsubscription(method: String, remoteId: String) {
        mutex.lock()
        defer { mutex.unlock() }

        unknownResponsesByRemoteId[remoteId] = nil

        do {
            try sendUnsubscriptionLocked(method: method, remoteId: remoteId)
        } catch {
            logger?.error("Did fail to unsubscribe \(remoteId): \(error)")
        }
    }

    /// Substrate ends a subscription only when given the ID it assigned, sent
    /// with the unsubscribe method that matches the subscribe method.
    private func sendUnsubscriptionLocked(method: String, remoteId: String) throws {
        // A remote subscription lives only as long as the socket that opened it.
        guard case .connected = state else {
            return
        }

        let request = try prepareRequest(
            method: method,
            params: [remoteId],
            options: JSONRPCOptions(resendOnReconnect: false)
        ) { [weak self] (result: Result<Bool, Error>) in
            self?.didReceiveUnsubscription(result, remoteId: remoteId)
        }

        send(request: request)
    }

    private func didReceiveUnsubscription(_ result: Result<Bool, Error>, remoteId: String) {
        mutex.lock()
        // Updates sent before the node handled the request found no handler.
        unknownResponsesByRemoteId[remoteId] = nil
        mutex.unlock()

        switch result {
        case .success(true):
            logger?.debug("Did unsubscribe \(remoteId)")
        case .success(false):
            logger?.warning("Node had no subscription \(remoteId) to end")
        case let .failure(error):
            logger?.warning("Did fail to unsubscribe \(remoteId): \(error)")
        }
    }

    static func unsubscriptionMethod(forSubscriptionRequest data: Data) -> String? {
        guard let request = try? JSONDecoder().decode(SubscriptionRequestMethod.self, from: data) else {
            return nil
        }

        return unsubscriptionMethod(forSubscriptionMethod: request.method)
    }

    /// Each Substrate subscription method has its own unsubscribe method; any
    /// other one answers `false` and the updates continue.
    static func unsubscriptionMethod(forSubscriptionMethod method: String) -> String? {
        if method == RPCMethod.submitAndWatchExtrinsic {
            return RPCMethod.unwatchExtrinsic
        }

        if let range = method.range(of: "_subscribe") {
            return method.replacingCharacters(in: range, with: "_unsubscribe")
        }

        if method.hasPrefix("subscribe_") {
            return "un" + method
        }

        return nil
    }
}

/// Only keyed storage and runtime watches promise an initial value.
/// An unfiltered storage watch can legitimately stay quiet after its ACK.
private struct SubscriptionStartup {
    private struct Storage: Decodable {
        let changes: [[String?]]
    }

    let method: String
    let deadline: Int
    var keys: Set<String>
    var needsSnapshot: Bool { method == "state_runtimeVersion" || !keys.isEmpty }

    init?(data: Data, deadline: Int) {
        let decoder = JSONDecoder()
        guard let request = try? decoder.decode(SubscriptionRequestMethod.self, from: data) else { return nil }
        self.deadline = deadline
        switch request.method {
        case RPCMethod.storageSubscribe:
            method = "state_storage"
            let params = try? decoder.decode(JSONRPCInfo<[[String]]>.self, from: data).params
            keys = Set((params?.first ?? []).map { $0.lowercased() })
        case RPCMethod.runtimeVersionSubscribe:
            method = "state_runtimeVersion"
            keys = []
        default:
            return nil
        }
    }

    static func updatedKeys(in data: Data) -> Set<String> {
        guard let update = try? JSONDecoder().decode(JSONRPCSubscriptionUpdate<Storage>.self, from: data) else {
            return []
        }
        return Set(update.params.result.changes.compactMap { change -> String? in
            guard change.count == 2, let key = change[0] else { return nil }
            // Null is an absent account. A present value must encode whole bytes.
            if let value = change[1] {
                guard value.hasPrefix("0x"), value.utf8.count.isMultiple(of: 2),
                      value.dropFirst(2).allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
            }
            return key.lowercased()
        })
    }
}

private struct NodeHealthMonitor {
    enum Action {
        case probe
        case wait
        case recover(String)
    }

    var health: Result<Health, Error>?
    var finalizedHead: Result<String, Error>?
    var headsWithoutPush: [UInt16: Set<String>] = [:]
    var walletMethods: [UInt16: String] = [:]
    var startups: [UInt16: SubscriptionStartup] = [:]
    private(set) var tickCount = 0
    private(set) var stable = false
    private var started = false
    private var failures = 0
    private var syncing = 0
    private var lastHead: String?
    private var unchanged = 0

    // Only acknowledged finality streams participate. The first poll sets a
    // baseline. A repeated hash or a slow chain cannot advance this counter.
    mutating func hasSilentFinalityStream() -> Bool {
        guard case let .success(hash) = finalizedHead, !hash.isEmpty else { return false }
        for identifier in headsWithoutPush.keys {
            headsWithoutPush[identifier]?.insert(hash)
            if headsWithoutPush[identifier]?.count == 3 { return true }
        }
        return false
    }

    mutating func tick(interval: TimeInterval) -> Action {
        guard started else {
            started = true
            return .probe
        }

        tickCount += 1
        stable = false
        if startups.values.contains(where: { $0.deadline <= tickCount }) {
            return .recover("wallet subscription did not deliver initial data")
        }

        // Keep at most one outstanding pair. A late response can still
        // recover the sample without recycling a live request identifier.
        guard let health, let finalizedHead else {
            failures += 1
            return failures >= 3 ? .recover("unanswered probe") : .wait
        }
        self.health = nil
        self.finalizedHead = nil

        let status = try? health.get()
        let head = try? finalizedHead.get()
        // Some providers disable an individual RPC. A valid answer from the
        // other method is enough when the server explicitly says so.
        if (status == nil && !health.methodUnavailable) ||
            (head == nil && !finalizedHead.methodUnavailable) ||
            (status == nil && head == nil) || head?.isEmpty == true {
            failures += 1
            return failures >= 3 ? .recover("repeated RPC errors") : .probe
        }
        failures = 0
        if let status, status.isSyncing || (status.shouldHavePeers && status.peers == 0) {
            syncing += 1
        } else {
            syncing = 0
        }
        if syncing >= 3, Double(syncing) * interval >= 180 {
            return .recover("persistent synchronization or missing peers")
        }

        // Count observed intervals only. A suspended app, or a slow chain
        // returning the same hash for a few minutes, is not a stale node.
        unchanged = head != nil && head == lastHead ? unchanged + 1 : 0
        lastHead = head
        if unchanged >= 3, Double(unchanged) * interval >= 30 * 60 {
            return .recover("finalized head did not advance")
        }
        stable = syncing == 0 && startups.isEmpty
        return .probe
    }
}

private extension Result where Failure == Error {
    var methodUnavailable: Bool {
        guard case let .failure(error) = self else { return false }
        return (error as? JSONRPCError)?.code == -32601
    }
}

private struct SubscriptionRequestMethod: Decodable {
    let method: String
}

/// Reads the subscription ID from a subscribe response.
private struct RemoteSubscriptionIdHandler: JSONRPCResponseHandling {
    let onRemoteId: (String) -> Void

    func handle(data: Data) {
        guard let response = try? JSONDecoder().decode(JSONRPCData<String>.self, from: data) else {
            return
        }

        onRemoteId(response.result)
    }

    func handle(error _: Error) {}
}


private final class RPCWriteAuthorization: WebSocketWriteAuthorizing {
    private let application: JSONRPCWriteAuthorizing
    init(_ application: JSONRPCWriteAuthorizing) { self.application = application }
    func authorize(_ handoff: () throws -> Void) throws { try application.authorize(handoff) }
}
