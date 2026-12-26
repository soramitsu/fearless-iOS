import Foundation
import RobinHood
import SSFUtils
import SSFModels
import Web3
import SSFChainRegistry
import SSFRuntimeCodingService
import SSFChainConnection
import TonAPI
import OpenAPIRuntime
import HTTPTypes

enum TonAPITransportError: Error {
    case invalidRequestURL(path: String, method: HTTPRequest.Method, baseURL: URL)
    case notHTTPResponse(URLResponse)
    case missingResponse
    case responseTooLarge(actualBytes: Int, maximumBytes: Int)
}

enum TonAPITransportPolicy {
    static let requestTimeout: TimeInterval = 15
    static let resourceTimeout: TimeInterval = 30
    static let maximumResponseBytes = 2 * 1024 * 1024
    static let maximumRequestBodyBytes = 1 * 1024 * 1024
    static let followsRedirects = false
}

/// Authentication-bearing API calls must never follow a redirect because Foundation otherwise
/// decides header forwarding after the server has already selected the next origin.
final class TonAPINoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static func redirectedRequest(_: URLRequest) -> URLRequest? {
        nil
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(Self.redirectedRequest(request))
    }
}

final class TonAPIBoundedSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class RequestCancellationState: @unchecked Sendable {
        let lock = NSLock()
        var isCancelled = false
    }

    private struct RequestState {
        var data = Data()
        var response: URLResponse?
        let continuation: CheckedContinuation<(Data, URLResponse), Error>
    }

    private let maximumResponseBytes: Int
    private let lock = NSLock()
    private var states: [Int: RequestState] = [:]

    init(maximumResponseBytes: Int) {
        self.maximumResponseBytes = maximumResponseBytes
    }

    var inFlightRequestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return states.count
    }

    func data(for request: URLRequest, session: URLSession) async throws -> (Data, URLResponse) {
        let task = session.dataTask(with: request)
        let cancellationState = RequestCancellationState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                cancellationState.lock.lock()
                let wasCancelled = cancellationState.isCancelled
                if !wasCancelled {
                    lock.lock()
                    states[task.taskIdentifier] = RequestState(continuation: continuation)
                    lock.unlock()
                }
                cancellationState.lock.unlock()

                if wasCancelled {
                    task.cancel()
                    continuation.resume(throwing: CancellationError())
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            self.cancel(task: task, cancellationState: cancellationState)
        }
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if response.expectedContentLength > Int64(maximumResponseBytes) {
            resolveOversized(task: dataTask, actualBytes: Int(response.expectedContentLength))
            completionHandler(.cancel)
            return
        }

        lock.lock()
        if var state = states[dataTask.taskIdentifier] {
            state.response = response
            states[dataTask.taskIdentifier] = state
        }
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var oversizedActual: Int?
        lock.lock()
        if var state = states[dataTask.taskIdentifier] {
            let (nextCount, overflowed) = state.data.count.addingReportingOverflow(data.count)
            if overflowed || nextCount > maximumResponseBytes {
                oversizedActual = overflowed ? Int.max : nextCount
            } else {
                state.data.append(data)
                states[dataTask.taskIdentifier] = state
            }
        }
        lock.unlock()

        if let oversizedActual {
            resolveOversized(task: dataTask, actualBytes: oversizedActual)
            dataTask.cancel()
        }
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        lock.lock()
        let state = states.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let state else {
            return
        }

        if let error {
            state.continuation.resume(throwing: error)
        } else if let response = state.response {
            state.continuation.resume(returning: (state.data, response))
        } else {
            state.continuation.resume(throwing: TonAPITransportError.missingResponse)
        }
    }

    private func resolveOversized(task: URLSessionTask, actualBytes: Int) {
        lock.lock()
        let state = states.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        state?.continuation.resume(
            throwing: TonAPITransportError.responseTooLarge(
                actualBytes: actualBytes,
                maximumBytes: maximumResponseBytes
            )
        )
    }

    private func cancel(
        task: URLSessionTask,
        cancellationState: RequestCancellationState
    ) {
        cancellationState.lock.lock()
        cancellationState.isCancelled = true
        lock.lock()
        let state = states.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        cancellationState.lock.unlock()

        task.cancel()
        state?.continuation.resume(throwing: CancellationError())
    }
}

final class TonAPIURLSessionTransport: ClientTransport, @unchecked Sendable {
    private let session: URLSession
    private let delegate: TonAPIBoundedSessionDelegate

    init(configuration: URLSessionConfiguration? = nil) {
        let configuration = configuration ?? .ephemeral
        configuration.timeoutIntervalForRequest = TonAPITransportPolicy.requestTimeout
        configuration.timeoutIntervalForResource = TonAPITransportPolicy.resourceTimeout
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        delegate = TonAPIBoundedSessionDelegate(
            maximumResponseBytes: TonAPITransportPolicy.maximumResponseBytes
        )
        session = URLSession(
            configuration: configuration,
            delegate: delegate,
            delegateQueue: nil
        )
    }

    var inFlightRequestCount: Int { delegate.inFlightRequestCount }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var urlRequest = try await URLRequest(request, body: body, baseURL: baseURL)
        urlRequest.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        let (data, response) = try await delegate.data(for: urlRequest, session: session)
        let httpResponse = try HTTPResponse.from(urlResponse: response)
        // Testnet omits Event.fees. The pinned schema expects a JSON value,
        // including null. Quotes always use the trace transaction's total_fees.
        if operationID == Operations.emulateMessageToEvent.id, httpResponse.status.code == 200,
           TonAPIClientFactory.reviewedSendNetwork(for: baseURL) == .testnet,
           var event = try JSONSerialization.jsonObject(with: data) as? [String: Any],
           event["fees"] == nil {
            event["fees"] = NSNull()
            return (httpResponse, HTTPBody(try JSONSerialization.data(withJSONObject: event)))
        }
        let responseBody: HTTPBody? = data.isEmpty ? nil : HTTPBody(data)
        return (httpResponse, responseBody)
    }
}

private struct TonAPIAuthorizationMiddleware: ClientMiddleware {
    let token: String

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID _: String,
        next: @Sendable(HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard TonAPIClientFactory.isValidAuthorizationToken(token),
              TonAPIClientFactory.canAttachAuthorization(to: baseURL)
        else {
            return try await next(request, body, baseURL)
        }

        var authenticated = request
        authenticated.headerFields[.authorization] = "Bearer \(token)"
        return try await next(authenticated, body, baseURL)
    }
}

final class TonAPIClientFactory {
    /// Do not change the two origins without a migration. The record of a sent TON message names the one that it went
    /// through, and is refused under any other: it would hold its sender for good.
    static let canonicalAuthenticatedOrigin = URL(string: "https://tonapi.io")!
    /// Binary-owned allowlist for operations that expose a signed bearer BOC.
    /// Read-only balance clients may still use other valid registry nodes, but native
    /// submission must remain pinned to an independently reviewed exact origin.
    static let canonicalTestnetOrigin = URL(string: "https://testnet.tonapi.io")!
    static let reviewedProductionSendOrigins = [canonicalAuthenticatedOrigin, canonicalTestnetOrigin]

    private let tonAPIURL: URL
    private let token: String

    var serverURL: URL { tonAPIURL }
    var usesAuthorization: Bool { Self.isValidAuthorizationToken(token) }
    var hasReviewedProductionSendCredential: Bool {
        usesAuthorization && Self.isReviewedProductionSendServerURL(tonAPIURL)
    }

    init(tonAPIURL: URL, token: String) {
        self.tonAPIURL = tonAPIURL
        self.token = Self.canAttachAuthorization(to: tonAPIURL) && Self.isValidAuthorizationToken(token) ? token : ""
    }

    static func isValidServerURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.host?.isEmpty == false,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              components.percentEncodedPath.isEmpty || components.percentEncodedPath == "/"
        else {
            return false
        }
        return true
    }

    static func canAttachAuthorization(to url: URL) -> Bool {
        reviewedSendNetwork(for: url) != nil
    }

    static func reviewedSendNetwork(for url: URL) -> TonTransferNetwork? {
        if hasExactOrigin(url, canonical: canonicalAuthenticatedOrigin) { return .mainnet }
        if hasExactOrigin(url, canonical: canonicalTestnetOrigin) { return .testnet }
        return nil
    }

    static func isValidAuthorizationToken(_ token: String) -> Bool {
        let bytes = Array(token.utf8)
        return !bytes.isEmpty && bytes.count <= 4096 && bytes.allSatisfy { byte in
            (0x21 ... 0x7E).contains(byte)
        }
    }

    static func isReviewedProductionSendServerURL(_ url: URL) -> Bool {
        reviewedProductionSendOrigins.contains { canonical in
            hasExactOrigin(url, canonical: canonical)
        }
    }

    private static func hasExactOrigin(_ url: URL, canonical: URL) -> Bool {
        guard isValidServerURL(url),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let canonical = URLComponents(url: canonical, resolvingAgainstBaseURL: false)
        else {
            return false
        }

        return components.scheme?.lowercased() == canonical.scheme?.lowercased() &&
            components.host?.lowercased() == canonical.host?.lowercased() &&
            components.port == canonical.port
    }

    func tonAPIClient(configuration: URLSessionConfiguration? = nil) -> Client {
        let transport = TonAPIURLSessionTransport(configuration: configuration)
        let middlewares: [any ClientMiddleware] = token.isEmpty ? [] : [TonAPIAuthorizationMiddleware(token: token)]

        return Client(
            serverURL: tonAPIURL,
            transport: transport,
            middlewares: middlewares
        )
    }
}

private extension URLRequest {
    init(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL
    ) async throws {
        let requestPath = request.path ?? ""
        guard
            TonAPIClientFactory.isValidServerURL(baseURL),
            var baseURLComponents = URLComponents(string: baseURL.absoluteString),
            let requestURLComponents = URLComponents(string: requestPath),
            requestURLComponents.scheme == nil,
            requestURLComponents.host == nil,
            requestURLComponents.user == nil,
            requestURLComponents.password == nil,
            requestURLComponents.fragment == nil,
            requestURLComponents.percentEncodedPath.hasPrefix("/"),
            !requestURLComponents.percentEncodedPath.hasPrefix("//"),
            let decodedPath = requestURLComponents.percentEncodedPath.removingPercentEncoding,
            decodedPath.hasPrefix("/"),
            !decodedPath.hasPrefix("//"),
            !decodedPath.contains("\\"),
            !decodedPath.split(separator: "/", omittingEmptySubsequences: false).contains("."),
            !decodedPath.split(separator: "/", omittingEmptySubsequences: false).contains("..")
        else {
            throw TonAPITransportError.invalidRequestURL(
                path: request.path ?? "<nil>",
                method: request.method,
                baseURL: baseURL
            )
        }

        // Valid server URLs may use either an empty path or a single trailing slash.
        // The generated operation path is already absolute, so replacement avoids a
        // double slash such as https://tonapi.io//v2/... without permitting base paths.
        baseURLComponents.percentEncodedPath = requestURLComponents.percentEncodedPath
        baseURLComponents.percentEncodedQuery = requestURLComponents.percentEncodedQuery

        guard let resolvedURL = baseURLComponents.url else {
            throw TonAPITransportError.invalidRequestURL(
                path: request.path ?? "<nil>",
                method: request.method,
                baseURL: baseURL
            )
        }

        self.init(url: resolvedURL)
        httpMethod = request.method.rawValue

        for header in request.headerFields {
            setValue(header.value, forHTTPHeaderField: header.name.canonicalName)
        }

        if let body {
            httpBody = try await Data(
                collecting: body,
                upTo: TonAPITransportPolicy.maximumRequestBodyBytes
            )
        }
    }
}

private extension HTTPResponse {
    static func from(urlResponse: URLResponse) throws -> HTTPResponse {
        guard let httpResponse = urlResponse as? HTTPURLResponse else {
            throw TonAPITransportError.notHTTPResponse(urlResponse)
        }

        var headers = HTTPFields()
        for (key, value) in httpResponse.allHeaderFields {
            guard
                let rawName = key as? String,
                let name = HTTPField.Name(rawName),
                let stringValue = value as? String
            else {
                continue
            }

            headers[name] = stringValue
        }

        return HTTPResponse(status: .init(code: httpResponse.statusCode), headerFields: headers)
    }
}

protocol ChainRegistryProtocol: AnyObject {
    var availableChainIds: Set<ChainModel.Id>? { get }
    var availableChains: [ChainModel] { get }
    /// Includes enabled Substrate networks whose connection could not be created.
    var substrateChainsForStatus: [ChainModel] { get }
    var chainsTypesMap: [String: Data] { get }

    func resetConnection(for chainId: ChainModel.Id)
    func retryConnection(for chainId: ChainModel.Id)
    func getConnection(for chainId: ChainModel.Id) -> ChainConnection?
    func getEthereumConnection(for chainId: ChainModel.Id) -> Web3.Eth?
    /// Replaces `failed`, the EVM connection of a network whose node stopped answering, and returns the connection to
    /// retry on: the network's next node, or the node the user chose, rebuilt.
    func failoverEthereumConnection(for chainId: ChainModel.Id, failed: Web3.Eth) -> Web3.Eth?
    func getTonApiClientFactory() throws -> TonAPIClientFactory
    func getRuntimeProvider(for chainId: ChainModel.Id) -> RuntimeProviderProtocol?
    func getChain(for chainId: ChainModel.Id) -> ChainModel?
    func getChainForMutationAuthorization(for chainId: ChainModel.Id) -> ChainModel?
    func chainsSubscribe(
        _ target: AnyObject,
        runningInQueue: DispatchQueue,
        updateClosure: @escaping ([DataProviderChange<ChainModel>]) -> Void
    )
    func chainsUnsubscribe(_ target: AnyObject)
    func syncUp()
    func performHotBoot()
    func performColdBoot()
    func subscribeToChains()
}

extension ChainRegistryProtocol {
    var substrateChainsForStatus: [ChainModel] {
        availableChains.filter { !$0.disabled && getConnection(for: $0.chainId) != nil }
    }

    // Unqualified implementations cannot authorize new-feature signing.
    func getChainForMutationAuthorization(for _: ChainModel.Id) -> ChainModel? { nil }

    // Implementations without EVM node failover keep the failed connection.
    func failoverEthereumConnection(for _: ChainModel.Id, failed _: Web3.Eth) -> Web3.Eth? { nil }
}

final class ChainRegistry {
    private let snapshotHotBootBuilder: SnapshotHotBootBuilderProtocol
    private let runtimeProviderPool: RuntimeProviderPoolProtocol
    private let connectionPools: [any ConnectionPoolProtocol]
    private let chainSyncService: ChainSyncServiceProtocol
    private let runtimeSyncService: RuntimeSyncServiceProtocol
    private let chainsTypesSyncService: ChainsTypesSyncServiceProtocol
    private let chainProvider: StreamableProvider<ChainModel>
    private let specVersionSubscriptionFactory: SpecVersionSubscriptionFactoryProtocol
    private let processingQueue = DispatchQueue(label: "jp.co.soramitsu.chain.registry")
    private let logger: LoggerProtocol?
    private let eventCenter: EventCenterProtocol
    private let networkIssuesCenter: NetworkIssuesCenterProtocol
    // Every read and write of the state below goes through this lock. A `lazy var`
    // would create it on first use, and two threads can then each create one.
    private let readLock = ReaderWriterLock()
    // Socket state changes arrive on the queue shared by every chain's socket. They
    // look the chain up here, so that queue never waits for a chain list update.
    private let connectionStateQueue = DispatchQueue(label: "jp.co.soramitsu.chain.registry.connection-state")
    private let chainsTypesLock = NSLock()

    private var substrateConnectionPool: ConnectionPool? {
        connectionPools.first(where: { $0 is ConnectionPool }) as? ConnectionPool
    }

    private var ethereumConnectionPool: EthereumConnectionPool? {
        connectionPools.first(where: { $0 is EthereumConnectionPool }) as? EthereumConnectionPool
    }

    // MARK: - State

    private var chains: [ChainModel] = []
    // Setup failures belong in the status sheet, never in the set of usable chains.
    private var failedSubstrateSetups: [ChainModel.Id: ChainModel] = [:]
    private var storedChainsTypesMap: [String: Data] = [:]
    private var runtimeVersionSubscriptions: [ChainModel.Id: SpecVersionSubscriptionProtocol] = [:]
    private var tonApiClientFactory: TonAPIClientFactory?
    private var tonApiChainId: ChainModel.Id?

    // The types sync publishes this from its own queue while chains are being set up.
    var chainsTypesMap: [String: Data] {
        chainsTypesLock.lock()
        defer { chainsTypesLock.unlock() }
        return storedChainsTypesMap
    }

    // MARK: - Constructor

    init(
        snapshotHotBootBuilder: SnapshotHotBootBuilderProtocol,
        runtimeProviderPool: RuntimeProviderPoolProtocol,
        connectionPools: [any ConnectionPoolProtocol],
        chainSyncService: ChainSyncServiceProtocol,
        runtimeSyncService: RuntimeSyncServiceProtocol,
        chainsTypesSyncService: ChainsTypesSyncServiceProtocol,
        chainProvider: StreamableProvider<ChainModel>,
        specVersionSubscriptionFactory: SpecVersionSubscriptionFactoryProtocol,
        networkIssuesCenter: NetworkIssuesCenterProtocol,
        logger: LoggerProtocol? = nil,
        eventCenter: EventCenterProtocol
    ) {
        self.snapshotHotBootBuilder = snapshotHotBootBuilder
        self.runtimeProviderPool = runtimeProviderPool
        self.connectionPools = connectionPools
        self.chainSyncService = chainSyncService
        self.runtimeSyncService = runtimeSyncService
        self.chainsTypesSyncService = chainsTypesSyncService
        self.chainProvider = chainProvider
        self.specVersionSubscriptionFactory = specVersionSubscriptionFactory
        self.networkIssuesCenter = networkIssuesCenter
        self.logger = logger
        self.eventCenter = eventCenter
        self.eventCenter.add(observer: self, dispatchIn: .global())

        connectionPools.forEach { $0.setDelegate(self) }
    }

    // MARK: - Private handle subscription methods

    private func handleChainModel(_ changes: [DataProviderChange<ChainModel>]) {
        guard !changes.isEmpty else {
            return
        }

        readLock.exclusivelyWrite { [weak self] in
            guard let self else {
                return
            }

            changes.forEach { change in
                do {
                    switch change {
                    case let .insert(storedChain), let .update(storedChain):
                        // An insert can name a chain the registry already holds: each new subscription
                        // delivers every stored chain as an insert. It replaces the entry like an update.
                        try self.handleStoredChain(storedChain)
                    case let .delete(chainId):
                        self.handleDelete(chainId)
                    }
                } catch {
                    let chainName = change.item?.name ?? "unknown"
                    self.logger?.error("Chain: \(chainName), Unexpected error on handling chains update: \(error)")
                }
            }

            self.eventCenter.notify(with: ChainsSetupCompleted())
        }
    }

    // MARK: - Private DataProviderChange handle methods

    /// Sets up a chain the registry does not hold, or brings the entry it holds up to the stored model.
    /// Setting a held chain up again would add a second entry for it, keep the pool's connection to
    /// the old node and leak the first runtime version subscription.
    private func handleStoredChain(_ storedChain: ChainModel) throws {
        failedSubstrateSetups[storedChain.chainId] = nil
        let currentChain = chains.first { $0.chainId == storedChain.chainId }
        // Stored data can predate this build: retirement applies before any download succeeds.
        guard let offeredChain = NetworkRetirement.offered(storedChain), !offeredChain.disabled else {
            if currentChain != nil {
                handleDelete(storedChain.chainId)
            }
            return
        }

        guard let chain = currentChain else {
            try handleInsert(offeredChain)
            return
        }

        if chainKind(for: chain) != chainKind(for: offeredChain) {
            // Tear down with the old model's kind, then set up the new one.
            handleDelete(chain.chainId)
            try handleInsert(offeredChain)
        } else if chain.nodes != offeredChain.nodes ||
            chain.selectedNode != offeredChain.selectedNode ||
            chain.assets != offeredChain.assets {
            // Runtime providers keep their own chain model, so asset changes rebuild them.
            try handleUpdate(offeredChain)
        } else if chain != offeredChain {
            // Options or other metadata changed: keep the connection, publish the new model.
            chains = chains.map { $0.chainId == offeredChain.chainId ? offeredChain : $0 }
        }
    }

    private func handleInsert(_ chain: ChainModel) throws {
        switch chainKind(for: chain) {
        case .substrate:
            try handleNewSubstrateChain(newChain: chain)
        case .ethereum:
            try handleNewEthereumChain(newChain: chain)
        case .ton:
            handleTonChain(chain)
        case .universal:
            handleUniversalChain(chain)
        }
    }

    private func handleUpdate(_ chain: ChainModel) throws {
        switch chainKind(for: chain) {
        case .substrate:
            try handleUpdatedSubstrateChain(updatedChain: chain)
        case .ethereum:
            try handleUpdatedEthereumChain(updatedChain: chain)
        case .ton:
            handleTonChain(chain)
        case .universal:
            handleUniversalChain(chain)
        }
    }

    private func handleDelete(_ chainId: ChainModel.Id) {
        failedSubstrateSetups[chainId] = nil
        guard let removedChain = chains.first(where: { $0.chainId == chainId }) else {
            return
        }

        switch chainKind(for: removedChain) {
        case .substrate:
            handleDeletedSubstrateChain(chainId: chainId)
        case .ethereum:
            handleDeletedEthereumChain(chainId: chainId)
        case .ton:
            handleDeletedChain(chainId: chainId)
        case .universal:
            handleDeletedChain(chainId: chainId)
        }
    }

    // MARK: - Private substrate methods

    private func setupRuntimeVersionSubscription(for chain: ChainModel, connection: ChainConnection) {
        let subscription = specVersionSubscriptionFactory.createSubscription(
            for: chain.chainId,
            connection: connection
        )

        subscription.subscribe()

        runtimeVersionSubscriptions[chain.chainId] = subscription
    }

    private func clearRuntimeSubscription(for chainId: ChainModel.Id) {
        if let subscription = runtimeVersionSubscriptions[chainId] {
            subscription.unsubscribe()
        }

        runtimeVersionSubscriptions[chainId] = nil
    }

    private func handleNewSubstrateChain(newChain: ChainModel) throws {
        let connection: ChainConnection
        do {
            guard let substrateConnectionPool else { throw ChainRegistryError.connectionUnavailable }
            connection = try substrateConnectionPool.setupConnection(for: newChain)
        } catch {
            failedSubstrateSetups[newChain.chainId] = newChain
            throw error
        }
        failedSubstrateSetups[newChain.chainId] = nil
        let chainTypes = chainsTypesMap[newChain.chainId]

        runtimeProviderPool.setupRuntimeProvider(for: newChain, chainTypes: chainTypes)
        runtimeSyncService.register(chain: newChain, with: connection)
        setupRuntimeVersionSubscription(for: newChain, connection: connection)

        chains.append(newChain)
    }

    private func handleUpdatedSubstrateChain(updatedChain: ChainModel) throws {
        handleDeletedSubstrateChain(chainId: updatedChain.chainId)
        try handleNewSubstrateChain(newChain: updatedChain)
    }

    private func handleDeletedSubstrateChain(chainId: ChainModel.Id) {
        runtimeProviderPool.destroyRuntimeProvider(for: chainId)
        clearRuntimeSubscription(for: chainId)
        runtimeSyncService.unregister(chainId: chainId)
        resetSubstrateConnection(for: chainId)
        chains = chains.filter { $0.chainId != chainId }
    }

    private func resetSubstrateConnection(for chainId: ChainModel.Id) {
        guard let substrateConnectionPool = self.substrateConnectionPool else {
            return
        }

        substrateConnectionPool.resetConnection(for: chainId)
    }

    // MARK: - Private ethereum methods

    private func handleNewEthereumChain(newChain: ChainModel) throws {
        guard let ethereumConnectionPool = self.ethereumConnectionPool else {
            return
        }
        chains.append(newChain)

        do {
            _ = try ethereumConnectionPool.setupConnection(for: newChain)
        } catch {
            logger?.customError(error)
        }
    }

    private func handleUpdatedEthereumChain(updatedChain: ChainModel) throws {
        guard let ethereumConnectionPool = self.ethereumConnectionPool else {
            return
        }

        ethereumConnectionPool.resetConnection(for: updatedChain.chainId)
        chains = chains.filter { $0.chainId != updatedChain.chainId }

        do {
            _ = try ethereumConnectionPool.setupConnection(for: updatedChain)
        } catch {
            logger?.customError(error)
        }

        chains.append(updatedChain)
    }

    private func handleDeletedEthereumChain(chainId: ChainModel.Id) {
        resetEthereumConnection(for: chainId)
        chains = chains.filter { $0.chainId != chainId }
    }

    private func resetEthereumConnection(for chainId: ChainModel.Id) {
        guard let ethereumConnectionPool else {
            return
        }

        ethereumConnectionPool.resetConnection(for: chainId)
    }

    private func handleTonChain(_ chain: ChainModel) {
        chains = chains.filter { $0.chainId != chain.chainId }
        chains.append(chain)

        guard let baseURL = try? Self.tonAPIBaseURL(for: chain) else {
            logger?.error("Missing TON node URL")
            if tonApiChainId == chain.chainId {
                tonApiClientFactory = nil
                tonApiChainId = nil
            }
            return
        }

        guard shouldUseTonChain(chain) else {
            if tonApiChainId == chain.chainId {
                tonApiClientFactory = nil
                tonApiChainId = nil
            }
            return
        }

        let token = TonAPIClientFactory.canAttachAuthorization(to: baseURL) ? currentTonApiKey : ""
        tonApiClientFactory = TonAPIClientFactory(tonAPIURL: baseURL, token: token)
        tonApiChainId = chain.chainId
    }

    static func resolveTonNode(for chain: ChainModel) -> ChainNodeModel? {
        chain.selectedNode ?? chain.nodes.sorted { $0.url.absoluteString < $1.url.absoluteString }.first
    }

    private var currentTonApiKey: String {
        #if DEBUG
            TonNodeApiKeyDebug.tonApiKey
        #else
            TonNodeApiKey.tonApiKey
        #endif
    }

    private func handleDeletedChain(chainId: ChainModel.Id) {
        chains = chains.filter { $0.chainId != chainId }
        if tonApiChainId == chainId {
            tonApiClientFactory = nil
            tonApiChainId = nil
        }
    }

    private func handleUniversalChain(_ chain: ChainModel) {
        chains = chains.filter { $0.chainId != chain.chainId }
        chains.append(chain)
    }

    // MARK: - Private others methods

    private func syncUpServices() {
        chainSyncService.syncUp()
        chainsTypesSyncService.syncUp()
    }
}

// MARK: - ChainRegistryProtocol

extension ChainRegistry: ChainRegistryProtocol {
    var substrateChainsForStatus: [ChainModel] {
        readLock.concurrentlyRead {
            chains.filter { chainKind(for: $0) == .substrate } + Array(failedSubstrateSetups.values)
        }
    }

    var availableChainIds: Set<ChainModel.Id>? {
        readLock.concurrentlyRead {
            var availableIds = Set(runtimeVersionSubscriptions.keys)
            availableIds.formUnion(chains.filter { $0.isEthereum }.map(\.chainId))

            availableIds.formUnion(chains.filter {
                !$0.disabled && TonChainSelection.network(for: $0) != nil
            }.map(\.chainId))

            return availableIds
        }
    }

    var availableChains: [ChainModel] {
        readLock.concurrentlyRead {
            chains
        }
    }

    func performColdBoot() {
        subscribeToChains()
        syncUpServices()
    }

    func performHotBoot() {
        guard readLock.concurrentlyRead({ chains.isEmpty }) else { return }
        snapshotHotBootBuilder.startHotBoot()
    }

    func subscribeToChains() {
        let updateClosure: ([DataProviderChange<ChainModel>]) -> Void = { [weak self] changes in
            self?.handleChainModel(changes)
        }

        let failureClosure: (Error) -> Void = { [weak self] error in
            self?.logger?.error("Unexpected error chains listener setup: \(error)")
        }

        let options = StreamableProviderObserverOptions(
            alwaysNotifyOnRefresh: false,
            waitsInProgressSyncOnAdd: false,
            refreshWhenEmpty: false
        )

        chainProvider.removeObserver(self)

        chainProvider.addObserver(
            self,
            // Submit writes in provider order so an older node update cannot overwrite a newer one.
            deliverOn: processingQueue,
            executing: updateClosure,
            failing: failureClosure,
            options: options
        )
    }

    func getConnection(for chainId: ChainModel.Id) -> ChainConnection? {
        guard let substrateConnectionPool = self.substrateConnectionPool else {
            return nil
        }

        return substrateConnectionPool.getConnection(for: chainId)
    }

    func getEthereumConnection(for chainId: ChainModel.Id) -> Web3.Eth? {
        readLock.concurrentlyRead {
            guard
                let ethereumConnectionPool = self.ethereumConnectionPool,
                let chain = chains.first(where: { $0.chainId == chainId })
            else {
                return nil
            }

            return try? ethereumConnectionPool.setupConnection(for: chain)
        }
    }

    func failoverEthereumConnection(for chainId: ChainModel.Id, failed: Web3.Eth) -> Web3.Eth? {
        readLock.concurrentlyRead {
            guard
                let ethereumConnectionPool = self.ethereumConnectionPool,
                let chain = chains.first(where: { $0.chainId == chainId })
            else {
                return nil
            }

            return ethereumConnectionPool.failover(for: chain, failed: failed)
        }
    }

    func getChain(for chainId: ChainModel.Id) -> ChainModel? {
        readLock.concurrentlyRead { chains.first(where: { $0.chainId == chainId }) }
    }

    func getChainForMutationAuthorization(for chainId: ChainModel.Id) -> ChainModel? {
        readLock.tryConcurrentlyRead { chains.first(where: { $0.chainId == chainId }) } ?? nil
    }

    func getRuntimeProvider(for chainId: ChainModel.Id) -> RuntimeProviderProtocol? {
        runtimeProviderPool.getRuntimeProvider(for: chainId)
    }

    func getTonApiClientFactory() throws -> TonAPIClientFactory {
        let resolvedTonApiClientFactory = readLock.concurrentlyRead { () -> TonAPIClientFactory? in
            guard let selectedTonChain = chains.first(where: shouldUseTonChain) else {
                return nil
            }

            if tonApiChainId == selectedTonChain.chainId, let cachedTonApiClientFactory = self.tonApiClientFactory {
                return cachedTonApiClientFactory
            }

            guard let baseURL = try? Self.tonAPIBaseURL(for: selectedTonChain) else {
                logger?.error("Missing TON node URL")
                return nil
            }

            let token = TonAPIClientFactory.canAttachAuthorization(to: baseURL) ? currentTonApiKey : ""
            return TonAPIClientFactory(tonAPIURL: baseURL, token: token)
        }

        guard let resolvedTonApiClientFactory else {
            throw ChainRegistryError.connectionUnavailable
        }

        return resolvedTonApiClientFactory
    }

    /// Creates a client for the exact chain being sent from. This deliberately does not use
    /// the environment-toggle/global TON selection used by balance subscriptions.
    func getTonApiClientFactory(for network: TonTransferNetwork) throws -> TonAPIClientFactory {
        let origin = network == .mainnet ? TonAPIClientFactory.canonicalAuthenticatedOrigin : TonAPIClientFactory.canonicalTestnetOrigin
        return TonAPIClientFactory(tonAPIURL: origin, token: currentTonApiKey)
    }

    func getTonApiClientFactory(for chain: ChainModel) throws -> TonAPIClientFactory {
        let baseURL = try Self.tonAPIBaseURL(for: chain)
        guard TonAPIClientFactory.isReviewedProductionSendServerURL(baseURL) else {
            throw ChainRegistryError.connectionUnavailable
        }
        let token = TonAPIClientFactory.canAttachAuthorization(to: baseURL) ? currentTonApiKey : ""
        return TonAPIClientFactory(tonAPIURL: baseURL, token: token)
    }

    static func tonAPIBaseURL(for chain: ChainModel) throws -> URL {
        guard let node = resolveTonNode(for: chain),
              TonAPIClientFactory.isValidServerURL(node.url)
        else {
            throw ChainRegistryError.connectionUnavailable
        }
        return node.url
    }

    func chainsSubscribe(
        _ target: AnyObject,
        runningInQueue: DispatchQueue,
        updateClosure: @escaping ([DataProviderChange<ChainModel>]) -> Void
    ) {
        let observerUpdateClosure = updateClosure
        let updateClosure: ([DataProviderChange<ChainModel>]) -> Void = { changes in
            runningInQueue.async {
                observerUpdateClosure(changes)
            }
        }

        let failureClosure: (Error) -> Void = { [weak self] error in
            self?.logger?.error("Unexpected error chains listener setup: \(error)")
        }

        let options = StreamableProviderObserverOptions(
            alwaysNotifyOnRefresh: false,
            waitsInProgressSyncOnAdd: false,
            refreshWhenEmpty: false
        )

        chainProvider.addObserver(
            target,
            deliverOn: processingQueue,
            executing: updateClosure,
            failing: failureClosure,
            options: options
        )
    }

    func chainsUnsubscribe(_ target: AnyObject) {
        chainProvider.removeObserver(target)
    }

    func syncUp() {
        DispatchQueue.global().async {
            self.syncUpServices()
        }
    }

    func resetConnection(for chainId: ChainModel.Id) {
        guard let chain = getChain(for: chainId) else {
            return
        }

        switch chainKind(for: chain) {
        case .substrate:
            resetSubstrateConnection(for: chain.chainId)
        case .ethereum:
            resetEthereumConnection(for: chain.chainId)
        case .ton:
            break
        case .universal:
            break
        }
    }

    func retryConnection(for chainId: ChainModel.Id) {
        if let currentConnection = getConnection(for: chainId) {
            currentConnection.retryNow()
            return
        }
        // Re-read inside the writer so a delayed tap cannot revive a removed
        // chain, overwrite a node change, or duplicate a successful retry.
        readLock.exclusivelyWrite { [weak self] in
            guard let self, self.getConnection(for: chainId) == nil else { return }
            do {
                if let failed = self.failedSubstrateSetups[chainId] {
                    try self.handleNewSubstrateChain(newChain: failed)
                } else if let chain = self.chains.first(where: { $0.chainId == chainId }),
                          self.chainKind(for: chain) == .substrate {
                    try self.handleUpdatedSubstrateChain(updatedChain: chain)
                } else {
                    return
                }
            } catch {
                self.logger?.error("Could not restore connection for \(chainId)")
            }
            self.eventCenter.notify(with: ChainsSetupCompleted())
        }
    }
}

private extension ChainRegistry {
    enum ChainKind {
        case substrate
        case ethereum
        case ton
        case universal
    }

    func chainKind(for chain: ChainModel) -> ChainKind {
        if chain.isTonCompatibilityChain {
            return .ton
        }

        if UniversalWalletChainAccountSupport.isUniversalWalletChain(chain.chainId) {
            return .universal
        }

        if chain.chainBaseType == .ethereum {
            return .ethereum
        }

        return .substrate
    }

    func shouldUseTonChain(_ chain: ChainModel) -> Bool {
        let isTestnetEnabled = LocalToggleService.shared.tonEnvListToggle.storageValue
        return chain.isTonCompatibilityChain && TonChainSelection.matchesSelectedEnvironment(chain: chain, isTestnetEnabled: isTestnetEnabled)
    }
}

// MARK: - ConnectionPoolDelegate

extension ChainRegistry: ConnectionPoolDelegate {
    func webSocketDidChangeState(chainId: SSFModels.ChainModel.Id, state: SSFUtils.WebSocketEngine.State) {
        // This runs on the socket queue while a chain list update can be running.
        // 4.2.1 read `chains` here without the lock and crashed at launch when the
        // update replaced the array mid-read. Waiting for the lock here would hold up
        // every socket, so the lookup moves to the registry's own serial queue, which
        // also keeps one chain's state changes in order.
        connectionStateQueue.async { [weak self] in
            guard let self else {
                return
            }

            let changedStateChain = self.readLock.concurrentlyRead {
                self.chains.first(where: { $0.chainId == chainId })
            }

            guard let changedStateChain else {
                return
            }

            self.eventCenter.notify(with: ChainReconnectingEvent(chain: changedStateChain, state: state))
        }
    }
}

// MARK: - EventVisitorProtocol

extension ChainRegistry: EventVisitorProtocol {
    func processRuntimeChainsTypesSyncCompleted(event: RuntimeChainsTypesSyncCompleted) {
        chainsTypesLock.lock()
        storedChainsTypesMap = event.versioningMap
        chainsTypesLock.unlock()
    }
}

// MARK: - SSF ChainRegistryProtocol adoptation

extension ChainRegistry: SSFChainRegistry.ChainRegistryProtocol {
    func getRuntimeProvider(
        chainId: SSFModels.ChainModel.Id,
        usedRuntimePaths _: [String: [String]],
        runtimeItem _: SSFModels.RuntimeMetadataItemProtocol?
    ) async throws -> SSFRuntimeCodingService.RuntimeProviderProtocol {
        let chain = readLock.concurrentlyRead { chains.first(where: { $0.chainId == chainId }) }

        guard let chain else {
            throw ChainRegistryError.chainUnavailable(chainId: chainId)
        }
        let chainTypes = chainsTypesMap[chainId]

        let runtimeProvider = runtimeProviderPool.setupRuntimeProvider(for: chain, chainTypes: chainTypes)
        return runtimeProvider
    }

    func getSubstrateConnection(for chain: SSFModels.ChainModel) throws -> SSFChainConnection.SubstrateConnection {
        guard let substrateConnectionPool = self.substrateConnectionPool else {
            throw ChainRegistryError.connectionUnavailable
        }
        let connection = try substrateConnectionPool.setupConnection(for: chain)
        return connection
    }

    func getEthereumConnection(for chain: SSFModels.ChainModel) throws -> SSFChainConnection.Web3EthConnection {
        guard let ethereumConnectionPool = self.ethereumConnectionPool else {
            throw ChainRegistryError.connectionUnavailable
        }
        let connection = try ethereumConnectionPool.setupConnection(for: chain)
        return connection
    }

    func getChain(for chainId: SSFModels.ChainModel.Id) async throws -> SSFModels.ChainModel {
        let chain = readLock.concurrentlyRead { chains.first(where: { $0.chainId == chainId }) }

        guard let chain else {
            throw ChainRegistryError.chainUnavailable(chainId: chainId)
        }

        return chain
    }

    func getChains() async throws -> [SSFModels.ChainModel] {
        availableChains
    }

    func getReadySnapshot(
        chainId: SSFModels.ChainModel.Id,
        usedRuntimePaths _: [String: [String]],
        runtimeItem _: SSFModels.RuntimeMetadataItemProtocol?
    ) async throws -> SSFRuntimeCodingService.RuntimeSnapshot {
        guard let runtimeProvider = getRuntimeProvider(for: chainId) else {
            throw RuntimeProviderError.providerUnavailable
        }
        guard let runtimeSnapshot = runtimeProvider.snapshot else {
            let snapshot = try await runtimeProvider.readySnapshot()
            return snapshot
        }
        return runtimeSnapshot
    }
}

// Reviewed registry transport hardening remains co-located.
// swiftlint:disable:this file_length
