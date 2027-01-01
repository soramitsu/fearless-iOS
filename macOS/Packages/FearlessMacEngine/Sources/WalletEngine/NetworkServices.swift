import Foundation
import WalletCore

struct NodePreferences: Codable {
    var custom: [String: [ChainNode]] = [:]
    var selected: [String: URL] = [:]
}

extension EngineStore {
    /// The user's node choices. Every RPC consults them, so nodes.json is read
    /// once and kept until it changes here. A failed read is not kept: the
    /// next call reads the file again, as before.
    func preferences() -> NodePreferences {
        if let nodePreferences {
            return nodePreferences
        }
        nodePreferenceReads += 1
        do {
            let value = try files.read(NodePreferences.self, "nodes.json") ?? NodePreferences()
            nodePreferences = value
            return value
        } catch {
            return NodePreferences()
        }
    }

    func editPreferences(_ edit: (inout NodePreferences) -> Void) throws {
        var value = try files.read(NodePreferences.self, "nodes.json") ?? NodePreferences()
        edit(&value)
        nodePreferences = nil
        try files.write(value, "nodes.json")
        nodePreferences = value
    }
}

/// A signed submission goes to the server that was asked and nowhere else.
/// Following a 307 or 308 would post it a second time, and the refusal of that
/// copy would read as the refusal of the first.
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                    newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// The accounts have to come from one answer, and no node that reads so many at once is up.
struct NodesReadTooLittle: Error { let isPinned: Bool }

struct SubmissionNotSent: Error {
    let reason: WalletError
}

/// The service works and asks for fewer requests (HTTP 429).
struct RateLimited: Error {
    let pause: Duration

    /// The time the service names, at most an hour. Nil when it names none.
    static func pause(asked response: HTTPURLResponse) -> Duration? {
        response.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .map { .seconds(min(max($0, 1), 3_600)) }
    }
}

actor NetworkServices: NodeServicing {
    let store: EngineStore
    let session: URLSession
    // Exact public transaction details are immutable once indexed. Share them across wallets and pages.
    let soraDetailCache = NSCache<NSString, NSData>()
    let tracking: TrackingSchedule
    let bitcoin: BitcoinNetworkService
    private var sockets: [ChainID: RPCSocket] = [:]
    private var verified: [ChainID: [URL: Date]] = [:]
    private var coolingDown: [ChainID: [URL: Date]] = [:]
    var soraRegistry: SoraAssetRegistry?
    var soraRegistryTask: Task<SoraAssetRegistry, Error>?
    var soraRegistryUntil = ContinuousClock.now
    var websiteTransactionReviews: [UUID: PreparedWebsiteTransaction] = [:]
    var swapReviews: [UUID: PolkaswapReview] = [:]
    var reviewedFees: [TransferRequest: FeeReview] = [:]
    var priceCache: [String: AssetPrice] = [:]
    var runtimes: [ChainID: SubstrateRuntime] = [:]
    var loading: [ChainID: (UInt64, Task<SubstrateRuntime, Error>)] = [:]
    var solanaListingHolds: [SolanaListingSupplier: SolanaListingHold] = [:]
    var solanaListed: [String: SolanaListedAccounts] = [:]
    var solanaInventoryTasks: [String: Task<SolanaInventory, Error>] = [:]
    var solanaMintCache: [String: (mint: SolanaMint, expires: ContinuousClock.Instant)] = [:]

    init(store: EngineStore, session: URLSession, tracking: TrackingSchedule = .init()) {
        soraDetailCache.totalCostLimit = 4 * 1024 * 1024
        self.tracking = tracking
        self.store = store; self.session = session
        bitcoin = store.bitcoin
    }

    func nodes(for chainID: ChainID) async -> [ChainNode] {
        await endpoints(chainID).all
    }

    func selectedNode(for chainID: ChainID) async -> ChainNode? {
        await endpoints(chainID).selected
    }

    /// The network's nodes and the user's pick among them, from one look at
    /// the preferences.
    private func endpoints(_ chainID: ChainID) async -> (all: [ChainNode], selected: ChainNode?) {
        guard let network = try? Catalog.chain(chainID), network.ecosystem != .bitcoin, network.iroha == nil, network.ton == nil else { return ([], nil) }
        let preferences = await store.preferences()
        let all = network.nodes + (preferences.custom[chainID.rawValue] ?? [])
        let url = preferences.selected[chainID.rawValue]
        return (all, all.first { $0.url == url })
    }

    func selectNode(_ node: ChainNode?, for chainID: ChainID) async {
        if let node, !(await nodes(for: chainID)).contains(node) {
            return
        }
        try? await store.editPreferences { $0.selected[chainID.rawValue] = node?.url }
        await sockets.removeValue(forKey: chainID)?.close()
    }

    func addCustomNode(name: String, url: URL, for chainID: ChainID) async throws -> ChainNode {
        let chain = try Catalog.chain(chainID)
        guard chain.ecosystem != .bitcoin, chain.iroha == nil, chain.ton == nil else { throw WalletError.unsupportedChain }
        guard ["wss", "https"].contains(url.scheme?.lowercased()), url.host != nil, url.user == nil,
              url.password == nil else { throw WalletError.network("Enter a secure RPC endpoint for this network.") }
        guard chain.ecosystem != .solana || url.scheme == "https" else {
            throw WalletError.network("Enter an HTTPS Solana RPC endpoint.")
        }
        try await check(url, chain, isolated: true)
        if let existing = await nodes(for: chainID).first(where: { $0.url == url }) {
            return existing
        }
        let node = ChainNode(name: name, url: url, isCustom: true)
        try await store.editPreferences {
            if !($0.custom[chainID.rawValue] ?? []).contains(where: { $0.url == url }) {
                $0.custom[chainID.rawValue, default: []].append(node)
            }
        }
        return node
    }

    func removeCustomNode(_ node: ChainNode, for chainID: ChainID) async {
        guard node.isCustom else { return }
        try? await store.editPreferences {
            $0.custom[chainID.rawValue]?.removeAll { $0.url == node.url }
            if $0.selected[chainID.rawValue] == node.url {
                $0.selected[chainID.rawValue] = nil
            }
        }
        await sockets.removeValue(forKey: chainID)?.close()
    }

    /// The nodes to try, in order, and whether the user pinned one.
    func ordered(_ id: ChainID) async -> (nodes: [ChainNode], pinned: Bool) {
        let (all, selected) = await endpoints(id)
        if let selected {
            return ([selected], true)
        }
        let priority = all
        let cooling = coolingDown[id] ?? [:]
        return (priority.filter { (cooling[$0.url] ?? .distantPast) < Date() } +
            priority.filter { (cooling[$0.url] ?? .distantPast) >= Date() }, false)
    }

    func socket(_ url: URL, _ chain: ChainID, forWatch: Bool = false) async -> RPCSocket {
        if forWatch {
            return RPCSocket(url: url, session: session)
        }
        if let existing = sockets[chain], existing.url == url {
            return existing
        }
        let old = sockets[chain]
        let next = RPCSocket(url: url, session: session)
        sockets[chain] = next
        await old?.close()
        return next
    }

    private func call(
        _ url: URL,
        _ chain: ChainID,
        _ method: String,
        _ params: [Any],
        _ timeout: TimeInterval,
        write: Bool = false,
        reportsLimit: Bool = false
    ) async throws -> Any {
        if url.scheme == "wss" {
            return try await socket(url, chain).request(method, params, timeout: timeout)
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": method,
            "params": params
        ])
        let (data, response) = try await session.data(for: req, delegate: write ? NoRedirect() : nil)
        if reportsLimit, !write, let http = response as? HTTPURLResponse, http.statusCode == 429 {
            throw RateLimited(pause: RateLimited.pause(asked: http) ?? .seconds(3))
        }
        if chain == .solanaMainnet, let http = response as? HTTPURLResponse,
           http.statusCode == 429 || (500 ... 599).contains(http.statusCode) {
            throw WalletError.network("Solana RPC endpoint is temporarily unavailable.")
        }
        guard let http = response as? HTTPURLResponse,
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], obj["id"] as? Int == 1 else {
            throw WalletError.network("Invalid response from the RPC endpoint.")
        }
        if obj["error"] != nil {
            throw RPCFault.error(in: obj)
        }
        guard (200 ..< 300).contains(http.statusCode), let result = obj["result"] else {
            throw WalletError.network("Invalid response from the RPC endpoint.")
        }
        return result
    }

    /// Repeats a read that the node put off because too many came at once. It never repeats a payment.
    private nonisolated static func patiently<Value>(
        until deadline: Date, isolation _: isolated (any Actor)? = #isolation, _ read: () async throws -> Value
    ) async throws -> Value {
        while true {
            do { return try await read() } catch let limit as RateLimited {
                guard Date().addingTimeInterval(TimeInterval(limit.pause.components.seconds)) < deadline else { throw limit }
                try await Task.sleep(for: limit.pause)
            }
        }
    }

    /// Asks one node several questions, at most four at a time, and returns the answers in the same order.
    /// PublicNode answered about 90 of these at once on 2026-12-31 and then a few each second.
    private func calls(_ url: URL, _ chain: ChainID, _ method: String, _ parts: [[Any]], until deadline: Date, _ limit: TimeInterval,
                       write: Bool) async throws -> [Any] {
        if parts.count == 1 { return try await [call(url, chain, method, parts[0], min(deadline.timeIntervalSinceNow, limit), write: write)] }
        return try await withThrowingTaskGroup(of: (index: Int, answer: Any).self) { group in
            var answers = [Int: Any](), next = 0
            while answers.count < parts.count {
                while next < parts.count, next - answers.count < 4 {
                    let index = next
                    group.addTask {
                        try await (index, Self.patiently(until: deadline) {
                            let time = min(deadline.timeIntervalSinceNow, limit)
                            guard time > 0 else { throw URLError(.timedOut) }
                            return try await self.call(url, chain, method, parts[index], time, reportsLimit: true)
                        })
                    }
                    next += 1
                }
                if let done = try await group.next() { answers[done.index] = done.answer }
            }
            return parts.indices.compactMap { answers[$0] }
        }
    }

    private func check(_ url: URL, _ chain: Catalog.Network, isolated: Bool = false, reportsLimit: Bool = false) async throws {
        let method: String
        let params: [Any]
        switch chain.ecosystem {
        case .bitcoin, .iroha, .ton: throw WalletError.unsupportedChain
        case .solana: (method, params) = ("getGenesisHash", [])
        case .evm: (method, params) = ("eth_chainId", [])
        case .substrate: (method, params) = ("chain_getBlockHash", [0])
        }
        let value: Any
        if isolated, url.scheme == "wss" {
            // Probing a candidate must leave an active transfer subscription on the selected node intact.
            let probe = RPCSocket(url: url, session: session)
            defer { Task { await probe.close() } }
            value = try await probe.request(method, params, timeout: 6)
        } else {
            value = try await call(url, chain.id, method, params, 6, reportsLimit: reportsLimit)
        }
        if chain.ecosystem == .solana {
            guard value as? String == Self.solanaMainnetGenesis else {
                throw WalletError.network("Endpoint belongs to a different Solana cluster.")
            }
            return
        }
        let expected = chain.evmID.map { "0x" + String($0, radix: 16) } ?? ("0x" + chain.id.rawValue)
        guard (value as? String)?.lowercased() == expected
        else { throw WalletError.network("Endpoint belongs to a different network.") }
    }

    func rpc(_ id: ChainID, _ method: String, _ params: [Any] = [], write: Bool = false,
             beforeWrite: (@Sendable () async throws -> Void)? = nil) async throws -> Any {
        try await rpc(id, method, write: write, beforeWrite: beforeWrite) { _ in [params] }[0].answer
    }

    /// One question in as many requests as a node needs. All answers are from the same node:
    /// if it fails one of them, the next node is asked everything. Nil passes a node over.
    func rpc(_ id: ChainID, _ method: String, write: Bool = false, beforeWrite: (@Sendable () async throws -> Void)? = nil,
             parts: (URL) -> [[Any]]?) async throws -> [(params: [Any], answer: Any)] {
        let chain = try Catalog.chain(id)
        let deadline = Date().addingTimeInterval(15)
        let route = await ordered(id)
        var endpoints = route.nodes
        // HTTPS supports compression for the large metadata response. Keep multiplexed
        // WebSockets for interactive calls and honor an explicitly selected endpoint.
        if method == "state_getMetadata", !route.pinned {
            endpoints = endpoints.filter { $0.url.scheme == "https" } + endpoints.filter { $0.url.scheme != "https" }
        }
        var wasPassedOver = false
        for (index, node) in endpoints.enumerated() {
            try Task.checkCancellation()
            guard deadline.timeIntervalSinceNow > 0 else { break }
            guard let requests = parts(node.url) else {
                wasPassedOver = true
                continue
            }
            var startedRequest = false
            // A read in many parts may take longer: a second more for each part.
            let isLong = !write && requests.count > 1
            let until = isLong ? deadline.addingTimeInterval(TimeInterval(requests.count)) : deadline
            do {
                if write || (verified[id]?[node.url] ?? .distantPast) < Date() {
                    try await Self.patiently(until: until) { try await check(node.url, chain, reportsLimit: isLong) }
                    verified[id, default: [:]][node.url] = Date().addingTimeInterval(60)
                }
                if let beforeWrite {
                    do { try await beforeWrite() }
                    catch { throw SubmissionNotSent(reason: .transferRejected("The website request is no longer approved.")) }
                }
                startedRequest = true
                let answers = try await calls(
                    node.url,
                    id,
                    method,
                    requests,
                    until: until,
                    index == endpoints.count - 1 || method == "state_getMetadata" ? 15 : 6,
                    write: write
                )
                return zip(requests, answers).map { (params: $0, answer: $1) }
            } catch let unsent as SubmissionNotSent { throw unsent }
            catch is CancellationError { throw CancellationError() }
            catch let error as URLError where error.code == .cancelled { throw CancellationError() }
            catch let fault as RPCFault where startedRequest {
                // A node without a token index can still service other reads. Keep the same
                // minimum slot when trying the next endpoint and never reroute a pinned call.
                if id == .solanaMainnet, !write, !route.pinned, index + 1 < endpoints.count {
                    if method == "getTokenAccountsByOwner", fault.code == -32010 || fault.code == -32601 {
                        continue
                    }
                    if method == "getMultipleAccounts", fault.code == -32016,
                       (requests.first?.last as? [String: Any])?["minContextSlot"] != nil {
                        continue
                    }
                    // Another node may read more accounts at once.
                    if method == "getMultipleAccounts", fault.code == -32602 { continue }
                }
                if write, method == "eth_sendRawTransaction" || method == "sendTransaction" {
                    throw fault
                }
                throw WalletError.network(fault.message)
            } catch {
                try Task.checkCancellation()
                verified[id]?[node.url] = nil
                coolingDown[id, default: [:]][node.url] = Date().addingTimeInterval(30)
                if endpoints.count == 1, !write {
                    throw WalletError.network("RPC at \(node.url.host ?? chain.name) failed.")
                }
                if write, startedRequest {
                    throw WalletError.network("Submission status unknown. Check activity before retrying.")
                }
            }
        }
        if wasPassedOver { throw NodesReadTooLittle(isPinned: route.pinned) }
        let error = WalletError.network("No responding node for \(chain.name).")
        if write {
            throw SubmissionNotSent(reason: error)
        }
        throw error
    }

    /// One node per host, for a question that needs two independent answers.
    func distinctHosts(_ id: ChainID) async -> [URL] {
        var hosts = Set<String>()
        return await ordered(id).nodes.map(\.url).filter { url in url.host.map { hosts.insert($0.lowercased()).inserted } ?? false }
    }

    /// Asks this one node, after checking that it serves the network.
    func ask(_ url: URL, _ id: ChainID, _ method: String, _ params: [Any] = []) async throws -> Any {
        try await proveNetwork(of: url, id)
        return try await call(url, id, method, params, 8)
    }

    /// Checks that the node serves the network, unless it did within the last minute.
    func proveNetwork(of url: URL, _ id: ChainID) async throws {
        guard (verified[id]?[url] ?? .distantPast) < Date() else { return }
        try await check(url, Catalog.chain(id))
        verified[id, default: [:]][url] = Date().addingTimeInterval(60)
    }

    func watch(_ id: ChainID, extrinsic: String) async throws -> RPCSocket.Subscription {
        _ = try Catalog.chain(id)
        let endpoints = await ordered(id).nodes
        if endpoints.count == 1, endpoints.first?.url.scheme != "wss" {
            throw SubmissionNotSent(reason: .network("Select a secure WebSocket node to submit on this network."))
        }
        for node in endpoints where node.url.scheme == "wss" {
            let dedicated = await socket(node.url, id, forWatch: true)
            do { try await dedicated.verifyGenesis(id) }
            catch is CancellationError { await dedicated.close(); throw CancellationError() }
            catch { await dedicated.close(); try Task.checkCancellation(); continue }
            do { return try await dedicated.watch(extrinsic) }
            catch is CancellationError { await dedicated.close(); throw CancellationError() }
            catch let fault as RPCFault {
                await dedicated.close()
                let reason = [fault.message, fault.detail].compactMap { $0 }.joined(separator: ": ")
                let refused = SubmissionRefusal.substrate(code: fault.code, message: reason) == .refused
                throw refused ? WalletError.transferRejected(reason) : WalletError.network(reason)
            }
            catch { await dedicated.close(); try Task.checkCancellation(); throw WalletError.network("Submission status unknown. Check activity before retrying.") }
        }
        throw SubmissionNotSent(reason: .network("No responding WebSocket endpoint."))
    }
}
