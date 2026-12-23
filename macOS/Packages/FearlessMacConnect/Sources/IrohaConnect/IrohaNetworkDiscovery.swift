import Foundation
import WalletCore

enum IrohaNetworkDiscovery {
    enum Failure: LocalizedError {
        case unavailable, mismatch

        var errorDescription: String? {
            switch self {
            case .unavailable: "Could not verify the Iroha network. Check your internet connection and try again."
            case .mismatch: "This website link does not match the selected network. Request a new link from the website."
            }
        }
    }

    /// Cross-check the advertised identity with its genesis block, and the node's data model with the one pinned for that
    /// genesis, using only the wallet's configured origin, before opening an authenticated socket. The data model decides
    /// the account IDs and every Connect frame, so a mismatch ends the connection.
    static func verify(_ deployment: IrohaConnectNetwork, _ network: IrohaConnectNetworkID) async throws {
        guard let origin = URL(string: deployment.rawValue) else { throw Failure.unavailable }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            async let capabilities = read(origin.appending(path: "v1/accounts/capabilities"), using: session)
            async let genesis = read(origin.appending(path: "v1/explorer/blocks/1"), using: session)
            async let node = read(origin.appending(path: "v1/node/capabilities"), using: session)
            try await validate(deployment: deployment, network: network, capabilities: capabilities, genesis: genesis, node: node)
        } catch let error as Failure {
            throw error
        } catch {
            throw Failure.unavailable
        }
    }

    static func validate(deployment: IrohaConnectNetwork, network: IrohaConnectNetworkID, capabilities: Data, genesis: Data,
                         node: Data) throws {
        struct Node: Decodable { let data_model_version: Int }
        struct Capabilities: Decodable {
            let network_id: String
            let network_prefix: Int
        }
        struct Genesis: Decodable {
            let hash: String
            let height: Int
            let isRoot: Bool

            private enum CodingKeys: String, CodingKey { case hash, height, prev_block_hash }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                hash = try fields.decode(String.self, forKey: .hash)
                height = try fields.decode(Int.self, forKey: .height)
                isRoot = try fields.decodeNil(forKey: .prev_block_hash)
            }
        }
        let advertised = try JSONDecoder().decode(Capabilities.self, from: capabilities)
        let block = try JSONDecoder().decode(Genesis.self, from: genesis)
        let dataModel = try JSONDecoder().decode(Node.self, from: node).data_model_version
        guard network.literal == deployment.genesis, dataModel == deployment.dataModelVersion,
              advertised.network_prefix == deployment.addressPrefix, advertised.network_id == network.literal,
              block.height == 1, block.isRoot, block.hash == network.literal else { throw Failure.mismatch }
    }

    private static func read(_ url: URL, using session: URLSession) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard response.url == url, (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 16_384 else { throw Failure.unavailable }
            data.append(byte)
        }
        return data
    }
}
