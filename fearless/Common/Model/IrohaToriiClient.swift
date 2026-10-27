import Foundation

final class IrohaNoRedirectURLSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class IrohaNoRedirectHTTPTransport: UniversalWalletHTTPTransport {
    private let session: URLSession
    private let transport: URLSessionUniversalWalletHTTPTransport

    init(configuration: URLSessionConfiguration = .ephemeral) {
        session = URLSession(
            configuration: configuration,
            delegate: IrohaNoRedirectURLSessionDelegate(),
            delegateQueue: nil
        )
        transport = URLSessionUniversalWalletHTTPTransport(session: session)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func perform(_ request: URLRequest) async throws -> Data {
        try await transport.perform(request)
    }
}

enum IrohaMCPTransportError: Error, Equatable {
    case invalidResponse
}

protocol IrohaToriiClientProtocol {
    func health(baseURL: String?) async throws -> Data
    func accounts(baseURL: String?, limit: Int?, offset: Int64?, countMode: IrohaToriiCountMode?) async throws -> IrohaAccountListResponse
    func account(accountID: String, baseURL: String?, network: UniversalWalletRegistry.IrohaNetwork) async throws -> IrohaAccountListItem
    func accountAssets(
        accountID: String,
        baseURL: String?,
        limit: Int?,
        offset: Int64?,
        countMode: IrohaToriiCountMode?,
        asset: String?,
        scope: String?,
        network: UniversalWalletRegistry.IrohaNetwork
    ) async throws -> IrohaAccountAssetListResponse
    func accountHistory(
        accountID: String,
        baseURL: String?,
        limit: Int?,
        offset: Int64?,
        countMode: IrohaToriiCountMode?,
        assetID: String?,
        network: UniversalWalletRegistry.IrohaNetwork
    ) async throws -> IrohaAccountHistoryResponse
    func assetDefinitions(baseURL: String?) async throws -> IrohaAssetDefinitionListResponse
    func assetDefinitions(
        baseURL: String?,
        limit: Int?,
        offset: Int64?,
        countMode: IrohaToriiCountMode?
    ) async throws -> IrohaAssetDefinitionListResponse
    func assetDefinition(selector: String, baseURL: String?) async throws -> IrohaAssetDefinitionListItem
    func resolveAssetAlias(_ alias: String, baseURL: String?) async throws -> IrohaAssetAliasResolution
    func submitTransaction(noritoBytes: Data, baseURL: String?) async throws -> IrohaTransactionSubmissionReceipt
    func transactionStatus(hash: String, baseURL: String?, scope: IrohaTransactionStatusScope) async throws -> IrohaPipelineTransactionStatusResponse
    func mcpCapabilities(network: UniversalWalletRegistry.IrohaNetwork, baseURL: String?) async throws -> Data
    func mcpJSONRPC(
        _ request: IrohaMcpJsonRPCRequest,
        network: UniversalWalletRegistry.IrohaNetwork,
        baseURL: String?
    ) async throws -> IrohaMcpJsonRPCResponse
}

extension IrohaToriiClientProtocol {
    func assetDefinitions(
        baseURL: String?,
        limit _: Int?,
        offset: Int64?,
        countMode _: IrohaToriiCountMode?
    ) async throws -> IrohaAssetDefinitionListResponse {
        guard offset == nil || offset == 0 else {
            throw ConvenienceError(error: "Iroha asset-definition pagination is unavailable")
        }

        return try await assetDefinitions(baseURL: baseURL)
    }

    func accountHistory(
        accountID _: String,
        baseURL _: String?,
        limit _: Int?,
        offset _: Int64?,
        countMode _: IrohaToriiCountMode?,
        assetID _: String?,
        network _: UniversalWalletRegistry.IrohaNetwork
    ) async throws -> IrohaAccountHistoryResponse {
        throw ConvenienceError(error: "Iroha account history is unavailable")
    }

    func resolveAssetAlias(
        _: String,
        baseURL _: String?
    ) async throws -> IrohaAssetAliasResolution {
        throw ConvenienceError(error: "Iroha asset-alias resolution is unavailable")
    }

    func assetDefinition(
        selector _: String,
        baseURL _: String?
    ) async throws -> IrohaAssetDefinitionListItem {
        throw ConvenienceError(error: "Iroha asset-definition lookup is unavailable")
    }
}

final class IrohaToriiClient: IrohaToriiClientProtocol {
    private let transport: UniversalWalletHTTPTransport
    private let defaultNetwork: UniversalWalletRegistry.IrohaNetwork
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(
        transport: UniversalWalletHTTPTransport = IrohaNoRedirectHTTPTransport(),
        defaultNetwork: UniversalWalletRegistry.IrohaNetwork = UniversalWalletRegistry.taira,
        decoder: JSONDecoder = JSONDecoder(),
        encoder: JSONEncoder = JSONEncoder()
    ) {
        self.transport = transport
        self.defaultNetwork = defaultNetwork
        self.decoder = decoder
        self.encoder = encoder
    }

    func health(baseURL: String? = nil) async throws -> Data {
        try await transport.perform(urlRequest(url: try IrohaToriiRoutes.healthURL(baseURL: resolvedBaseURL(baseURL))))
    }

    func accounts(
        baseURL: String? = nil,
        limit: Int? = nil,
        offset: Int64? = nil,
        countMode: IrohaToriiCountMode? = nil
    ) async throws -> IrohaAccountListResponse {
        try await get(
            try IrohaToriiRoutes.accountsURL(
                baseURL: resolvedBaseURL(baseURL),
                limit: limit,
                offset: offset,
                countMode: countMode
            )
        )
    }

    func account(
        accountID: String,
        baseURL: String? = nil,
        network: UniversalWalletRegistry.IrohaNetwork = UniversalWalletRegistry.taira
    ) async throws -> IrohaAccountListItem {
        try await get(
            try IrohaToriiRoutes.accountURL(
                accountID: normalizeWalletAccountID(accountID, network: network),
                baseURL: resolvedBaseURL(baseURL, network: network)
            )
        )
    }

    func accountAssets(
        accountID: String,
        baseURL: String? = nil,
        limit: Int? = nil,
        offset: Int64? = nil,
        countMode: IrohaToriiCountMode? = nil,
        asset: String? = nil,
        scope: String? = nil,
        network: UniversalWalletRegistry.IrohaNetwork = UniversalWalletRegistry.taira
    ) async throws -> IrohaAccountAssetListResponse {
        try await get(
            try IrohaToriiRoutes.accountAssetsURL(
                accountID: normalizeWalletAccountID(accountID, network: network),
                baseURL: resolvedBaseURL(baseURL, network: network),
                limit: limit,
                offset: offset,
                countMode: countMode,
                asset: asset,
                scope: scope
            )
        )
    }

    func accountHistory(
        accountID: String,
        baseURL: String? = nil,
        limit: Int? = nil,
        offset: Int64? = nil,
        countMode: IrohaToriiCountMode? = nil,
        assetID: String? = nil,
        network: UniversalWalletRegistry.IrohaNetwork = UniversalWalletRegistry.taira
    ) async throws -> IrohaAccountHistoryResponse {
        try await get(
            try IrohaToriiRoutes.accountHistoryURL(
                accountID: normalizeWalletAccountID(accountID, network: network),
                baseURL: resolvedBaseURL(baseURL, network: network),
                limit: limit,
                offset: offset,
                countMode: countMode,
                assetID: assetID
            )
        )
    }

    func assetDefinitions(baseURL: String? = nil) async throws -> IrohaAssetDefinitionListResponse {
        try await assetDefinitions(baseURL: baseURL, limit: nil, offset: nil, countMode: nil)
    }

    func assetDefinitions(
        baseURL: String? = nil,
        limit: Int? = nil,
        offset: Int64? = nil,
        countMode: IrohaToriiCountMode? = nil
    ) async throws -> IrohaAssetDefinitionListResponse {
        try await get(
            try IrohaToriiRoutes.assetDefinitionsURL(
                baseURL: resolvedBaseURL(baseURL),
                limit: limit,
                offset: offset,
                countMode: countMode
            )
        )
    }

    func assetDefinition(
        selector: String,
        baseURL: String? = nil
    ) async throws -> IrohaAssetDefinitionListItem {
        try await get(
            try IrohaToriiRoutes.assetDefinitionURL(
                selector: selector,
                baseURL: resolvedBaseURL(baseURL)
            )
        )
    }

    func resolveAssetAlias(
        _ alias: String,
        baseURL: String? = nil
    ) async throws -> IrohaAssetAliasResolution {
        let normalizedAlias = try IrohaToriiRoutes.normalizeAssetSelector(alias)
        var request = urlRequest(
            url: try IrohaToriiRoutes.assetAliasResolutionURL(baseURL: resolvedBaseURL(baseURL)),
            method: "POST"
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try encoder.encode(IrohaAssetAliasResolutionRequest(alias: normalizedAlias))

        let resolution: IrohaAssetAliasResolution = try decode(try await transport.perform(request))
        let normalizedAssetDefinitionID = try IrohaToriiRoutes.normalizeAssetSelector(
            resolution.assetDefinitionID
        )
        guard resolution.alias == normalizedAlias,
              normalizedAssetDefinitionID == resolution.assetDefinitionID else {
            throw ConvenienceError(error: "Iroha asset-alias resolution is not canonical")
        }
        return resolution
    }

    func submitTransaction(
        noritoBytes: Data,
        baseURL: String? = nil
    ) async throws -> IrohaTransactionSubmissionReceipt {
        var request = urlRequest(
            url: try IrohaToriiRoutes.submitTransactionURL(baseURL: resolvedBaseURL(baseURL)),
            method: "POST"
        )
        request.setValue("application/x-norito", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = noritoBytes

        return try decode(try await transport.perform(request))
    }

    func transactionStatus(
        hash: String,
        baseURL: String? = nil,
        scope: IrohaTransactionStatusScope = .auto
    ) async throws -> IrohaPipelineTransactionStatusResponse {
        try await get(
            try IrohaToriiRoutes.transactionStatusURL(
                hash: hash,
                baseURL: resolvedBaseURL(baseURL),
                scope: scope
            )
        )
    }

    func mcpCapabilities(
        network: UniversalWalletRegistry.IrohaNetwork = UniversalWalletRegistry.taira,
        baseURL: String? = nil
    ) async throws -> Data {
        try encoder.encode(
            await mcpJSONRPC(
                IrohaMcpJsonRPCRequest(id: "capabilities", method: "tools/list"),
                network: network,
                baseURL: baseURL
            )
        )
    }

    func mcpJSONRPC(
        _ request: IrohaMcpJsonRPCRequest,
        network: UniversalWalletRegistry.IrohaNetwork = UniversalWalletRegistry.taira,
        baseURL: String? = nil
    ) async throws -> IrohaMcpJsonRPCResponse {
        var urlRequest = urlRequest(
            url: try IrohaToriiRoutes.mcpURL(network: network, baseURL: resolvedBaseURL(baseURL, network: network)),
            method: "POST"
        )
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue(IrohaMcpJsonRPCRequest.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        urlRequest.setValue(request.method, forHTTPHeaderField: "Mcp-Method")
        let nameKey: String?
        switch request.method {
        case "tools/call", "prompts/get": nameKey = "name"
        case "resources/read": nameKey = "uri"
        default: nameKey = nil
        }
        if let nameKey, case let .string(name)? = request.params?[nameKey] {
            urlRequest.setValue(IrohaMcpJsonRPCRequest.mirroredHeaderValue(name), forHTTPHeaderField: "Mcp-Name")
        }
        urlRequest.httpBody = try encoder.encode(request)

        let data = try await transport.perform(urlRequest)
        let response: IrohaMcpJsonRPCResponse = try decode(data)
        let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let hasExactlyOnePayload = (envelope?["result"] != nil) != (envelope?["error"] != nil)
        let hasValidError = envelope?["error"] == nil || response.error != nil
        guard response.jsonrpc == "2.0", response.id == .string(request.id), hasExactlyOnePayload, hasValidError else {
            throw IrohaMCPTransportError.invalidResponse
        }
        return response
    }

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        try decode(try await transport.perform(urlRequest(url: url)))
    }

    private func normalizeWalletAccountID(
        _ accountID: String,
        network: UniversalWalletRegistry.IrohaNetwork
    ) throws -> String {
        try IrohaAddressCodec.parse(accountID, expectedDiscriminant: network.chainDiscriminant).i105
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        try decoder.decode(T.self, from: data)
    }

    private func urlRequest(url: URL, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        return request
    }

    private func resolvedBaseURL(
        _ baseURL: String?,
        network: UniversalWalletRegistry.IrohaNetwork? = nil
    ) throws -> String {
        if let baseURL {
            return baseURL
        }

        return try IrohaToriiRoutes.requireToriiBaseURL(network ?? defaultNetwork)
    }
}
