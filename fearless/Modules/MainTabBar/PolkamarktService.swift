import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

protocol PolkamarktRuntimeCatalogProviding {
    func markets() async throws -> [PolkamarktRuntimeMarketEntry]
}

struct EmptyPolkamarktRuntimeCatalogProvider: PolkamarktRuntimeCatalogProviding {
    func markets() async throws -> [PolkamarktRuntimeMarketEntry] { [] }
}

private enum PolkamarktStoredStatus: String, Decodable {
    case open = "Open"
    case locked = "Locked"
    case resolved = "Resolved"
    case cancelled = "Cancelled"

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        let value = try container.decode(String.self)
        guard let status = Self(rawValue: value) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported Polkamarkt status \(value)"
            )
        }
        self = status
    }
}

private struct PolkamarktStoredMarket: Decodable {
    let creator: AccountId
    let conditionId: UInt32
    let closeBlock: UInt32
    let status: PolkamarktStoredStatus

    private enum CodingKeys: String, CodingKey {
        case creator, conditionId, closeBlock, status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        creator = try container.decode(AccountId.self, forKey: .creator)
        conditionId = try container.decode(StringScaleMapper<UInt32>.self, forKey: .conditionId).value
        closeBlock = try container.decode(StringScaleMapper<UInt32>.self, forKey: .closeBlock).value
        status = try container.decode(PolkamarktStoredStatus.self, forKey: .status)
    }
}

private struct PolkamarktStoredCondition: Decodable {
    let question: Data

    private enum CodingKeys: String, CodingKey { case question }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let bytes = try container.decode([StringScaleMapper<UInt8>].self, forKey: .question)
        question = Data(bytes.map(\.value))
    }
}

private struct PolkamarktStoredConditionDetails: Decodable {
    let category: Data?

    private enum CodingKeys: String, CodingKey { case category }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let bytes = try? container.decode([StringScaleMapper<UInt8>].self, forKey: .category)
        category = bytes.map { Data($0.map(\.value)) }
    }
}

/// Runtime-backed catalog used alongside the indexer so newly created and
/// already-finalized markets remain discoverable during indexer lag. Reads are
/// performed through the registry's existing scoped SORA connection and never
/// create or retain a second websocket.
final class PolkamarktRuntimeStorageCatalogProvider: PolkamarktRuntimeCatalogProviding {
    private let chain: ChainModel
    private let runtimeService: RuntimeCodingServiceProtocol
    private let connection: JSONRPCEngine
    private let storageFactory: AsyncStorageRequestFactory

    init?(
        chain: ChainModel,
        storageFactory: AsyncStorageRequestFactory = AsyncStorageRequestDefault()
    ) {
        let registry = ChainRegistryFacade.sharedRegistry
        guard let runtimeService = registry.getRuntimeProvider(for: chain.chainId),
              let connection = registry.getConnection(for: chain.chainId) else {
            return nil
        }
        self.chain = chain
        self.runtimeService = runtimeService
        self.connection = connection
        self.storageFactory = storageFactory
    }

    func markets() async throws -> [PolkamarktRuntimeMarketEntry] {
        let factory = try await runtimeService.fetchCoderFactory()
        guard let module = factory.metadata.modules.first(where: {
            $0.name.caseInsensitiveCompare("Polkamarkt") == .orderedSame
        }),
            factory.metadata.getStorageMetadata(in: module.name, storageName: "Markets") != nil,
            factory.metadata.getStorageMetadata(in: module.name, storageName: "Conditions") != nil else {
            return []
        }

        let prefix = try StorageKeyFactory().createStorageKey(
            moduleName: module.name,
            storageName: "Markets"
        )
        let responses: [StorageResponse<PolkamarktStoredMarket>] = try await storageFactory.queryItemsByPrefix(
            engine: connection,
            keys: [prefix],
            factory: factory,
            storagePath: .polkamarktMarkets
        )
        let marketIdMapper = StorageKeySuffixMapper<StringScaleMapper<UInt32>>(
            type: "u32",
            suffixLength: MemoryLayout<UInt32>.size,
            coderFactoryClosure: { factory }
        )
        let decodedMarkets = responses.compactMap { response -> (UInt32, PolkamarktStoredMarket)? in
            guard let id = marketIdMapper.map(input: response.key)?.value,
                  let market = response.value else { return nil }
            return (id, market)
        }
        guard decodedMarkets.isNotEmpty else { return [] }

        let conditionIds = decodedMarkets.map { StringScaleMapper(value: $0.1.conditionId) }
        let conditionResponses: [StorageResponse<PolkamarktStoredCondition>] = try await storageFactory.queryItems(
            engine: connection,
            keyParams: conditionIds,
            factory: factory,
            storagePath: .polkamarktConditions
        )
        let conditions = Dictionary(
            uniqueKeysWithValues: zip(conditionIds, conditionResponses).compactMap { id, response in
                response.value.map { (id.value, $0) }
            }
        )

        var details = [UInt32: PolkamarktStoredConditionDetails]()
        if factory.metadata.getStorageMetadata(in: module.name, storageName: "ConditionDetails") != nil {
            let detailResponses: [StorageResponse<PolkamarktStoredConditionDetails>] = try await storageFactory.queryItems(
                engine: connection,
                keyParams: conditionIds,
                factory: factory,
                storagePath: .polkamarktConditionDetails
            )
            details = Dictionary(
                uniqueKeysWithValues: zip(conditionIds, detailResponses).compactMap { id, response in
                    response.value.map { (id.value, $0) }
                }
            )
        }

        return decodedMarkets.map { marketId, market in
            let condition = conditions[market.conditionId]
            let question = condition.flatMap { String(data: $0.question, encoding: .utf8) }
            let category = details[market.conditionId]?.category.flatMap {
                String(data: $0, encoding: .utf8)
            }
            return PolkamarktRuntimeMarketEntry(
                marketId: String(marketId),
                conditionId: String(market.conditionId),
                creator: try? market.creator.toAddress(using: chain.chainFormat),
                closeBlock: String(market.closeBlock),
                status: market.status.rawValue,
                mechanism: "DynamicPariMutuel",
                question: question,
                category: category
            )
        }
    }
}

struct PolkamarktSnapshot {
    let markets: [PolkamarktMarket]
    let currentBlock: String
    let capabilities: PolkamarktRuntimeCapabilities
}

enum PolkamarktEndpointResolver {
    static func rpcHTTPURL(for chain: ChainModel) -> URL? {
        guard let node = chain.selectedNode ?? chain.nodes.sorted(by: {
            $0.url.absoluteString < $1.url.absoluteString
        }).first else {
            return nil
        }
        var components = URLComponents(url: node.url, resolvingAgainstBaseURL: false)
        switch components?.scheme?.lowercased() {
        case "wss": components?.scheme = "https"
        case "ws": components?.scheme = "http"
        case "https", "http": break
        default: return nil
        }
        if let path = components?.path, path.hasSuffix("public-ws") {
            components?.path = String(path.dropLast(3))
        }
        return components?.url
    }
}

final class PolkamarktLiveService {
    let wallet: MetaAccountModel
    let chain: ChainModel
    let rpcClient: PolkamarktRPCClient?
    let indexerClient: PolkamarktIndexerClient?
    private let runtimeCatalog: PolkamarktRuntimeCatalogProviding
    private let accountCapabilityProvider: PolkamarktAccountCapabilityProviding

    init(
        wallet: MetaAccountModel,
        chain: ChainModel,
        runtimeCatalog: PolkamarktRuntimeCatalogProviding? = nil,
        accountCapabilityProvider: PolkamarktAccountCapabilityProviding? = nil,
        rpcTransport: PolkamarktHTTPTransport = PolkamarktURLSessionTransport(),
        indexerTransport: PolkamarktHTTPTransport = PolkamarktURLSessionTransport()
    ) {
        self.wallet = wallet
        self.chain = chain
        if let runtimeCatalog {
            self.runtimeCatalog = runtimeCatalog
        } else if let runtimeCatalog = PolkamarktRuntimeStorageCatalogProvider(chain: chain) {
            self.runtimeCatalog = runtimeCatalog
        } else {
            self.runtimeCatalog = EmptyPolkamarktRuntimeCatalogProvider()
        }
        self.accountCapabilityProvider = accountCapabilityProvider ?? PolkamarktAccountCapabilityProvider(
            wallet: wallet,
            chain: chain
        )
        rpcClient = PolkamarktEndpointResolver.rpcHTTPURL(for: chain).map {
            PolkamarktRPCClient(endpoint: $0, transport: rpcTransport)
        }
        if let endpoint = chain.externalApi?.history?.url {
            indexerClient = PolkamarktIndexerClient(endpoint: endpoint, transport: indexerTransport)
        } else {
            indexerClient = nil
        }
    }

    func snapshot() async throws -> PolkamarktSnapshot {
        let headerResult = try await readSnapshotValue { try await rpcClient?.currentBlock() ?? "0" }
        let currentBlock = (try? headerResult.get()) ?? "0"
        let capabilities = await PolkamarktCapabilityNegotiator.negotiate(chain: chain, rpcClient: rpcClient)
        try Task.checkCancellation()

        let indexedResult = try await readSnapshotValue { try await indexerClient?.markets() ?? [] }
        let runtimeResult = try await readSnapshotValue { try await runtimeCatalog.markets() }
        let indexed = (try? indexedResult.get()) ?? []
        let runtime = (try? runtimeResult.get()) ?? []

        let states = await snapshotStates(indexed: indexed, runtime: runtime, capabilities: capabilities)
        try Task.checkCancellation()
        if indexed.isEmpty, runtime.isEmpty {
            if case let .failure(error) = indexedResult { throw error }
            if case let .failure(error) = runtimeResult { throw error }
        }

        return PolkamarktSnapshot(
            markets: PolkamarktCatalog.merge(
                indexed: indexed,
                runtime: runtime,
                states: states,
                currentBlock: currentBlock
            ),
            currentBlock: currentBlock,
            capabilities: capabilities
        )
    }

    private func readSnapshotValue<T>(_ read: () async throws -> T) async throws -> Result<T, Error> {
        try Task.checkCancellation()
        do {
            let value = try await read()
            try Task.checkCancellation()
            return .success(value)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
            try Task.checkCancellation()
            return .failure(error)
        }
    }

    private func snapshotStates(
        indexed: [PolkamarktMarket],
        runtime: [PolkamarktRuntimeMarketEntry],
        capabilities: PolkamarktRuntimeCapabilities
    ) async -> [String: PolkamarktMarketState] {
        var states = [String: PolkamarktMarketState]()
        if capabilities.hasRPC("marketState"), let rpcClient {
            let ids = Set(indexed.map(\.marketId) + runtime.map(\.marketId))
            await withTaskGroup(of: (String, PolkamarktMarketState)?.self) { group in
                ids.prefix(64).forEach { marketId in
                    group.addTask {
                        guard let state = try? await rpcClient.marketState(marketId: marketId) else { return nil }
                        return (marketId, state)
                    }
                }
                for await result in group {
                    if let result { states[result.0] = result.1 }
                }
            }
        }
        return states
    }

    func history(marketId: String) async -> [PolkamarktHistoryPoint] {
        (try? await indexerClient?.history(marketId: marketId)) ?? []
    }

    func positions() async -> [PolkamarktPosition] {
        guard let account = wallet.fetch(for: chain.accountRequest())?.toAddress() else { return [] }
        return (try? await indexerClient?.positions(account: account)) ?? []
    }

    func indexedActivity() async -> PolkamarktIndexedAccountActivity {
        (try? await indexedActivityResult()) ?? PolkamarktIndexedAccountActivity(
            positions: [],
            trades: []
        )
    }

    func indexedActivityResult() async throws -> PolkamarktIndexedAccountActivity {
        guard let account = wallet.fetch(for: chain.accountRequest())?.toAddress() else {
            throw PolkamarktServiceError.unavailable("Add a SORA account to load Polkamarkt positions.")
        }
        guard let indexerClient else {
            throw PolkamarktServiceError.unavailable("The SORA account indexer is unavailable.")
        }
        async let positions = indexerClient.positions(account: account)
        async let trades = indexerClient.trades(account: account)
        let values = try await(positions, trades)
        return PolkamarktIndexedAccountActivity(positions: values.0, trades: values.1)
    }

    func claimable(marketId: String) async -> PolkamarktClaimable? {
        guard let account = wallet.fetch(for: chain.accountRequest())?.toAddress() else { return nil }
        return try? await rpcClient?.claimable(account: account, marketId: marketId)
    }

    func accountCapability() async -> PolkamarktAccountCapability {
        await accountCapabilityProvider.accountCapability()
    }
}
