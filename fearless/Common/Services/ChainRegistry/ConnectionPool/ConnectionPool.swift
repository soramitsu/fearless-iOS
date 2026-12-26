import Foundation
import SSFUtils
import SoraFoundation
import SSFModels

/// Host admission is applied after local preferences and remote catalog nodes are merged.
enum NodeEndpointPolicy {
    // Keep the reviewed order from the same catalog shipped to production.
    // Only read public nodes. The live registry owns chain enablement and metadata.
    private static let bundledNodes: [ChainModel.Id: [ChainNodeModel]] = {
        struct Entry: Decodable {
            let chainId: String
            let disabled: Bool
            let nodes: [ChainNodeModel]
        }
        guard let url = Bundle.main.url(forResource: "chains", withExtension: "json", subdirectory: "v13"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            return [:]
        }

        return entries.reduce(into: [:]) { result, entry in
            guard !entry.disabled else { return }
            result[entry.chainId] = entry.nodes.filter { $0.url.scheme == "wss" }
        }
    }()

    // The old Karura, Kabocha and Liberland lists have no working public route.
    // Only supplement these obsolete lists. Never revive a node removed by a newer list.
    private static let obsoleteNodes: [ChainModel.Id: Set<String>] = [
        "baf5aabe40646d11f0ee8abbdc64f4a4b7674925cba08e4a05ff9ebed6e2126b": [
            "wss://api-karura.n.dwellir.com", "wss://karura.polkawallet.io"
        ],
        "feb426ca713f0f46c96465b8f039890370cf6bfd687c9076ea2843f58a6ae8a7": [
            "wss://kabocha.jelliedowl.com"
        ],
        Chain.liberland.genesisHash: ["wss://mainnet.liberland.org"]
    ]

    static func orderedNodes(for chain: ChainModel) -> [ChainNodeModel] {
        let catalog = chain.nodes.sorted {
            ($0.url.absoluteString, $0.name) < ($1.url.absoluteString, $1.name)
        }
        guard !catalog.isEmpty, let bundled = bundledNodes[chain.chainId] else { return catalog }

        let urls = Set(catalog.map(\.url))
        let obsolete = obsoleteNodes[chain.chainId] ?? []
        let needsRecovery = urls.allSatisfy { obsolete.contains($0.absoluteString) }
        let preferred = bundled.filter { needsRecovery || urls.contains($0.url) }
        let preferredURLs = Set(preferred.map(\.url))
        return preferred + catalog.filter { !preferredURLs.contains($0.url) }
    }

    static func isSelectable(_ node: ChainNodeModel) -> Bool {
        node.url.scheme?.lowercased() == "wss" && isAllowed(node.url)
    }

    static func isAllowed(_ url: URL) -> Bool {
        guard var host = url.host?.lowercased(), !host.isEmpty else { return false }
        while host.hasSuffix(".") { host.removeLast() }
        return !["ws.mof.sora.org", "mof.sora.org", "mof3.sora.org", "207.254.29.218"].contains(host)
    }
}

enum ConnectionPoolError: LocalizedError {
    case onlyOneNode
    case noConnection

    var errorDescription: String? {
        switch self {
        case .onlyOneNode:
            return "No alternative network node is available."
        case .noConnection:
            return "No WebSocket node is available. Select a WS or WSS node in network settings."
        }
    }
}

protocol ConnectionPoolProtocol {
    associatedtype T

    func setupConnection(for chain: ChainModel) throws -> T
    func getConnection(for chainId: ChainModel.Id) -> T?
    func setDelegate(_ delegate: ConnectionPoolDelegate)
    func resetConnection(for chainId: ChainModel.Id)
}

protocol ConnectionPoolDelegate: AnyObject {
    func webSocketDidChangeState(chainId: ChainModel.Id, state: WebSocketEngine.State)
}

final class ConnectionPool {
    struct ConnectionWrapper {
        let chainId: String
        let connection: WeakWrapper
    }

    private let connectionFactory: ConnectionFactoryProtocol
    private let applicationHandler = ApplicationHandler()
    private let injector: NodeApiKeyInjector
    private weak var delegate: ConnectionPoolDelegate?

    private(set) var connections: SafeArray<ConnectionWrapper> = .init()

    init(connectionFactory: ConnectionFactoryProtocol, injector: NodeApiKeyInjector = NodeApiKeyInjector()) {
        self.connectionFactory = connectionFactory
        self.injector = injector
    }

    private func clearUnusedConnections() {
        let filtred = connections.filter { $0.connection.target != nil }
        connections.replace(array: filtred)
    }
}

// MARK: - ConnectionPoolProtocol

extension ConnectionPool: ConnectionPoolProtocol {
    typealias T = ChainConnection

    func setupConnection(for chain: ChainModel) throws -> ChainConnection {
        if let connection = getConnection(for: chain.chainId) {
            return connection
        }
        // Keep the user's preference first, but retain catalog fallbacks when
        // that endpoint is unavailable. This never rewrites the saved selection.
        let catalogNodes = NodeEndpointPolicy.orderedNodes(for: chain)
        let nodesForPreparing = chain.selectedNode.map { [$0] + catalogNodes } ?? catalogNodes
        var candidates = injector.injectKey(nodes: nodesForPreparing)
        if let backup = injector.authenticatedBackup(for: chain.chainId, catalog: catalogNodes) {
            candidates.append(backup)
        }
        var seen: Set<URL> = []
        let preparedUrls = candidates.filter { url in
            guard let scheme = url.scheme?.lowercased(), ["ws", "wss"].contains(scheme),
                  let host = url.host, !host.isEmpty, NodeEndpointPolicy.isAllowed(url)
            else {
                return false
            }
            return seen.insert(url).inserted
        }
        guard !preparedUrls.isEmpty else {
            throw ConnectionPoolError.noConnection
        }
        let connection = try connectionFactory.createConnection(
            connectionName: chain.chainId,
            for: preparedUrls,
            delegate: self
        )

        let wrapper = ConnectionWrapper(chainId: chain.chainId, connection: WeakWrapper(target: connection))
        connections.append(wrapper)
        return connection
    }

    func getConnection(for chainId: ChainModel.Id) -> ChainConnection? {
        connections.first(where: { $0.chainId == chainId })?.connection.target as? ChainConnection
    }

    func setDelegate(_ delegate: any ConnectionPoolDelegate) {
        self.delegate = delegate
    }

    func resetConnection(for chainId: ChainModel.Id) {
        if let connection = getConnection(for: chainId) {
            connection.disconnectIfNeeded()
        }
        connections.remove(where: { $0.chainId == chainId })
    }
}

// MARK: - WebSocketEngineDelegate

extension ConnectionPool: WebSocketEngineDelegate {
    func webSocketDidChangeState(
        engine: WebSocketEngine,
        from _: WebSocketEngine.State,
        to newState: WebSocketEngine.State
    ) {
        guard let chainId = engine.connectionName else {
            return
        }

        delegate?.webSocketDidChangeState(chainId: chainId, state: newState)
    }
}
