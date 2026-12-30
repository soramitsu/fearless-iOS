import Foundation
import SSFModels

struct NodeApiKeyInjector {
    private let apiKey: String

    init(apiKey: String? = nil) {
        #if DEBUG
            self.apiKey = apiKey ?? ""
        #else
            self.apiKey = apiKey ?? DwellirNodeApiKey.dwellirApiKey
        #endif
    }

    func injectKey(nodes: [ChainNodeModel]) -> [URL] {
        let authenticatedHost = #"^api-[a-z0-9]+(?:-[a-z0-9]+)*(?:\.n)?\.dwellir\.com$"#
        return nodes.map { node in
            // Names are user controlled. Only Dwellir's authenticated API hosts
            // accept this credential; public RPC hosts and custom paths do not.
            guard let components = URLComponents(url: node.url, resolvingAgainstBaseURL: false),
                  components.scheme?.lowercased() == "wss",
                  let host = components.host?.lowercased(),
                  host.range(of: authenticatedHost, options: .regularExpression) != nil,
                  components.port == nil || components.port == 443,
                  components.user == nil, components.password == nil,
                  components.query == nil, components.fragment == nil,
                  components.percentEncodedPath.isEmpty || components.percentEncodedPath == "/",
                  !apiKey.isEmpty,
                  !["true", "false", "null", "undefined"].contains(apiKey.lowercased()),
                  apiKey.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
            else {
                return node.url
            }

            return node.url.appendingPathComponent(apiKey)
        }
    }

    // For networks without a second public endpoint, use the app's existing
    // provider account only when configured. Never persist a credential URL.
    func authenticatedBackup(for chainId: ChainModel.Id, catalog: [ChainNodeModel]) -> URL? {
        guard !apiKey.isEmpty else { return nil }
        let primary: String
        let network: String
        switch chainId {
        case "a85cfb9b9fd4d622a5b28289a02347af987d8f73fa3108450e2b4a11c1ce5755":
            (primary, network) = ("rpc.basilisk.cloud", "basilisk")
        case "84322d9cddbf35088f1e54e9a85c967a41a56a4f43445768125e61af166c7d31":
            (primary, network) = ("ws.unique.network", "unique")
        case "e7e0962324a3b86c83404dbea483f25fb5dab4c224791c81b756cfc948006174":
            (primary, network) = ("parachain-rpc.origin-trail.network", "neuroweb")
        case "5d3c298622d5634ed019bf61ea4b71655030015bde9beb0d6a24743714462c86":
            (primary, network) = ("rpc-pendulum.prd.pendulumchain.tech", "pendulum")
        case Chain.soraMain.genesisHash:
            (primary, network) = ("mof2.sora.org", "sora-mainnet")
        case Chain.liberland.genesisHash:
            (primary, network) = ("liberland-rpc.n.dwellir.com", "liberland")
        default:
            return nil
        }
        guard catalog.contains(where: { $0.url.absoluteString == "wss://\(primary)" }),
              let url = URL(string: "wss://api-\(network).n.dwellir.com") else { return nil }
        let node = ChainNodeModel(url: url, name: "Dwellir", apikey: nil)
        guard let authenticated = injectKey(nodes: [node]).first, authenticated != url else { return nil }
        return authenticated
    }
}
