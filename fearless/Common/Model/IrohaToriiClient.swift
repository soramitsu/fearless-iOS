import Foundation
import CryptoKit
import SSFUtils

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
        transport = URLSessionUniversalWalletHTTPTransport(session: session) { response in
            try IrohaNoRedirectHTTPTransport.requireCompleteIrohaRouting(response)
        }
    }

    static func requireCompleteIrohaRouting(_ response: HTTPURLResponse) throws {
        func header(_ name: String) -> String? {
            response.value(forHTTPHeaderField: name)
        }
        let path = response.url?.path ?? ""
        let accountPage = path.contains("/v1/accounts/") && (path.hasSuffix("/assets") || path.hasSuffix("/history"))
        let routed = accountPage || path.hasSuffix("/v1/accounts") || path.hasSuffix("/v1/assets/definitions")
        let invalid = UniversalWalletHTTPTransportError.invalidResponse
        guard response.statusCode != 206, header("Content-Range") == nil else { throw invalid }
        if routed {
            guard response.statusCode == 200, response.mimeType?.lowercased() == "application/json" else { throw invalid }
        }

        // Some requests fan out to several routes. A nonempty partial result
        // must never replace a previously verified balance or history page.
        if response.allHeaderFields.keys.contains(where: {
            ($0 as? String)?.lowercased().hasPrefix("x-iroha-fanout-routes-") == true
        }) {
            guard let attempted = header("x-iroha-fanout-routes-attempted"),
                  let count = UInt64(attempted), count > 0, String(count) == attempted,
                  header("x-iroha-fanout-routes-succeeded") == attempted,
                  header("x-iroha-fanout-routes-failed") == "0",
                  header("x-iroha-fanout-routes-denied") == "0",
                  header("x-iroha-fanout-routes-unavailable") == "0",
                  header("x-iroha-fanout-routes-not-found") == "0" else { throw invalid }
        } else if routed {
            guard header("x-iroha-route-lane-id") == "0",
                  header("x-iroha-route-dataspace-id") == "0",
                  let route = header("x-iroha-routed-by"),
                  ["local", "proxy", "external"].contains(route) else { throw invalid }
        }
    }

    deinit {
        session.invalidateAndCancel()
    }

    func perform(_ request: URLRequest) async throws -> Data {
        try await transport.perform(request)
    }
}

/// Persist the reservation before POST. Only the public transaction hashes and
/// a digest of the payment details are needed to verify a receipt after restart.
actor PendingXorPayments {
    static let shared = PendingXorPayments()

    private struct Entry: Codable {
        let key: String
        let hash: String
        var entrypoint: String?
        var signed: String?
        var legacy: String?
        var appliedWithoutReceipt: Bool?
    }

    private var submitting = Set<String>()

    static func fileURL(for key: String) throws -> URL {
        let files = FileManager.default
        let directory = try files.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("PendingXorPayments", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(key.replacingOccurrences(of: "/", with: "_"))
    }

    private func read(_ key: String) throws -> Entry? {
        do {
            let data = try Data(contentsOf: Self.fileURL(for: key))
            let entry = try JSONDecoder().decode(Entry.self, from: data)
            guard entry.key == key, NativeXorTransfer.isTransactionHash(entry.hash) else {
                throw IrohaToriiRouteError.invalidHash
            }
            return entry
        } catch let error as NSError
            where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            // A previous version stored only the local hash. It cannot prove receipt equality.
            guard let old = UserDefaults.standard.object(forKey: key) else { return nil }
            guard let hash = old as? String, NativeXorTransfer.isTransactionHash(hash) else {
                throw IrohaToriiRouteError.invalidHash
            }
            return Entry(key: key, hash: hash)
        }
    }

    func existing(_ key: String) throws -> String? {
        guard !submitting.contains(key) else {
            throw TransferServiceError.transferFailed(reason: "Submission in progress. Do not resend.")
        }
        return try read(key)?.hash
    }

    func reserve(_ key: String, hash: String) throws -> String? {
        if let previous = try existing(key) { return previous }
        let data = try JSONEncoder().encode(Entry(key: key, hash: hash))
        try data.write(
            to: Self.fileURL(for: key),
            options: [.withoutOverwriting, .completeFileProtectionUntilFirstUserAuthentication]
        )
        submitting.insert(key)
        return nil
    }

    func saveReceipt(_ receipt: IrohaTransactionSubmissionPayload, key: String, hash: String) throws {
        guard submitting.contains(key), var entry = try read(key), entry.hash == hash else {
            throw IrohaToriiRouteError.invalidHash
        }
        entry.entrypoint = receipt.entrypointHash
        entry.signed = receipt.signedTransactionHash
        entry.legacy = receipt.txHash
        try replace(entry)
        submitting.remove(key)
    }

    private func replace(_ entry: Entry) throws {
        let data = try JSONEncoder().encode(entry)
        try data.write(
            to: Self.fileURL(for: entry.key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    func submissionInterrupted(_ key: String) {
        // Keep the reservation even if the server never returned a receipt.
        submitting.remove(key)
    }

    func clear(_ key: String, hash: String, applied: Bool) throws {
        guard !submitting.contains(key), var entry = try read(key), entry.hash == hash else {
            throw IrohaToriiRouteError.invalidHash
        }
        let missingReceipt = TransferServiceError.transferFailed(
            reason: "Applied without a verified receipt. Do not resend. Check Activity. " + hash
        )
        // A later contradictory status cannot release an already applied reservation.
        guard entry.appliedWithoutReceipt != true else { throw missingReceipt }
        if applied {
            guard NativeXorTransfer.matchesReceipt(
                hash: hash, entrypoint: entry.entrypoint, signed: entry.signed, legacy: entry.legacy
            ) else {
                entry.appliedWithoutReceipt = true
                try replace(entry)
                throw missingReceipt
            }
        }
        do {
            try FileManager.default.removeItem(at: Self.fileURL(for: key))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
            guard UserDefaults.standard.string(forKey: key) == hash else { throw IrohaToriiRouteError.invalidHash }
        }
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// A retry uses the same key even if a new timestamp would change the signed hash.
struct IrohaPaymentIdentity {
    let ledger: NativeXorTransfer.Ledger
    /// Names both accounts by their data model 5 address and the ledger by the origin of its balances. The same payment
    /// keeps this key when the ledger migrates and its accounts get new addresses.
    let key: String
    /// The key of a payment left open by an earlier version of the app, which used the addresses as written.
    let earlierKey: String

    init(
        ledger: NativeXorTransfer.Ledger,
        asset: String,
        sender: String,
        recipient: String,
        amount: String,
        metadata: IrohaTransactionMetadata = .none
    ) {
        self.ledger = ledger
        let account = { IrohaAddressCodec.committedAddress($0) ?? $0 }
        key = Self.key([ledger.balancesOrigin, asset, account(sender), account(recipient), amount], metadata)
        earlierKey = Self.key([ledger.genesis, asset, sender, recipient, amount], metadata)
    }

    private static func key(_ payment: [String], _ metadata: IrohaTransactionMetadata) -> String {
        var fields = payment
        let values = metadata.values
        for name in values.keys.sorted() {
            fields.append(name)
            fields.append(values[name] ?? "")
        }
        let details = fields.joined(separator: "\u{0}")
        return "iroha.pending." + Data(SHA256.hash(data: Data(details.utf8))).base64EncodedString()
    }
}

protocol IrohaToriiClientProtocol {
    func verifyPaymentNetwork(_ ledger: NativeXorTransfer.Ledger) async throws
    func verifyXorTerms(ledger: NativeXorTransfer.Ledger) async throws
    /// The fee of the next payment from `accountID`, under the verified terms.
    func paymentFee(ledger: NativeXorTransfer.Ledger, accountID: String) async throws -> NativeXorTransfer.Fee
    func health(baseURL: String?) async throws -> Data
    func accounts(baseURL: String?, limit: Int?, cursor: String?) async throws -> IrohaAccountListResponse
    func account(accountID: String, baseURL: String?, network: UniversalWalletRegistry.IrohaNetwork) async throws -> IrohaAccountListItem
    func accountAssets(
        accountID: String,
        baseURL: String?,
        limit: Int?,
        cursor: String?,
        network: UniversalWalletRegistry.IrohaNetwork
    ) async throws -> IrohaAccountAssetListResponse
    func accountHistory(
        accountID: String,
        baseURL: String?,
        limit: Int?,
        cursor: String?,
        filter: String?,
        network: UniversalWalletRegistry.IrohaNetwork
    ) async throws -> IrohaAccountHistoryResponse
    func assetDefinitions(baseURL: String?) async throws -> IrohaAssetDefinitionListResponse
    func assetDefinitions(
        baseURL: String?,
        limit: Int?,
        cursor: String?
    ) async throws -> IrohaAssetDefinitionListResponse
    func assetDefinition(selector: String, baseURL: String?) async throws -> IrohaAssetDefinitionListItem
    func resolveAssetAlias(_ alias: String, baseURL: String?) async throws -> IrohaAssetAliasResolution
    func submitTransaction(noritoBytes: Data, baseURL: String?) async throws -> IrohaTransactionSubmissionReceipt
    func transactionStatus(hash: String, baseURL: String?, scope: IrohaTransactionStatusScope) async throws -> IrohaPipelineTransactionStatusResponse
}

extension IrohaToriiClientProtocol {
    func verifyPaymentNetwork(_: NativeXorTransfer.Ledger) async throws {
        throw IrohaToriiRouteError.invalidBaseURL
    }

    func verifyXorTerms(ledger _: NativeXorTransfer.Ledger) async throws {
        throw NativeXorTransfer.Failure.unavailableFee
    }

    func paymentFee(ledger _: NativeXorTransfer.Ledger, accountID _: String) async throws -> NativeXorTransfer.Fee {
        throw NativeXorTransfer.Failure.unavailableFee
    }

    /// A pending payment must be resolved before asking the wallet to sign again.
    func reconcilePendingPayment(_ identity: IrohaPaymentIdentity) async throws -> String? {
        for key in [identity.key, identity.earlierKey] {
            if let previous = try await PendingXorPayments.shared.existing(key) {
                return try await waitForSettlement(previous, origin: identity.ledger.origin, key: key)
            }
        }
        return nil
    }

    func submitAndConfirm(_ payment: IrohaSignedTransfer, identity: IrohaPaymentIdentity) async throws -> String {
        guard !payment.signedTransaction.isEmpty, let hash = payment.transactionHashHex,
              NativeXorTransfer.isTransactionHash(hash) else { throw IrohaToriiRouteError.invalidHash }
        let ledger = identity.ledger
        let key = identity.key
        try Task.checkCancellation()
        if let previous = try await PendingXorPayments.shared.existing(identity.earlierKey) {
            return try await waitForSettlement(previous, origin: ledger.origin, key: identity.earlierKey)
        }
        if let previous = try await PendingXorPayments.shared.reserve(key, hash: hash) {
            // A retry only checks the earlier payment, even after relaunch.
            return try await waitForSettlement(previous, origin: ledger.origin, key: key)
        }
        do {
            let receipt = try await submitTransaction(noritoBytes: payment.signedTransaction, baseURL: ledger.origin)
            guard NativeXorTransfer.matchesReceipt(
                hash: hash, entrypoint: receipt.payload.entrypointHash,
                signed: receipt.payload.signedTransactionHash, legacy: receipt.payload.txHash
            ) else {
                throw IrohaToriiRouteError.invalidHash
            }
            try await PendingXorPayments.shared.saveReceipt(receipt.payload, key: key, hash: hash)
        } catch {
            await PendingXorPayments.shared.submissionInterrupted(key)
            throw TransferServiceError.transferFailed(
                reason: "Submission unconfirmed. Do not resend. Check Activity. " + hash
            )
        }
        return try await waitForSettlement(hash, origin: ledger.origin, key: key)
    }

    private func waitForSettlement(_ hash: String, origin: String, key: String) async throws -> String {
        guard NativeXorTransfer.isTransactionHash(hash) else { throw IrohaToriiRouteError.invalidHash }
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            try Task.checkCancellation()
            if let response = try? await transactionStatus(hash: hash, baseURL: origin, scope: .global) {
                guard NativeXorTransfer.matches(hash: hash, reported: response.hash), response.scope == "global" else { break }
                if response.resolvedFrom == "state" {
                    switch response.status.kind {
                    case "Applied" where (response.status.blockHeight ?? 0) > 0:
                        try await PendingXorPayments.shared.clear(key, hash: hash, applied: true)
                        return hash
                    case "Rejected", "Expired":
                        try await PendingXorPayments.shared.clear(key, hash: hash, applied: false)
                        throw TransferServiceError.transferFailed(reason: "Transfer rejected or expired.")
                    default: break
                    }
                }
            }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        throw TransferServiceError.transferFailed(reason: "Settlement unknown. Check Activity before retrying. " + hash)
    }

    func assetDefinitions(
        baseURL: String?,
        limit _: Int?,
        cursor: String?
    ) async throws -> IrohaAssetDefinitionListResponse {
        guard cursor == nil else {
            throw ConvenienceError(error: "Iroha asset-definition pagination is unavailable")
        }

        return try await assetDefinitions(baseURL: baseURL)
    }

    func accountHistory(
        accountID _: String,
        baseURL _: String?,
        limit _: Int?,
        cursor _: String?,
        filter _: String?,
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

private struct IrohaPaymentCapabilities: Decodable {
    let networkID: String
    let networkPrefix: Int

    private enum CodingKeys: String, CodingKey {
        case networkID = "network_id"
        case networkPrefix = "network_prefix"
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

    func verifyPaymentNetwork(_ ledger: NativeXorTransfer.Ledger) async throws {
        try NativeXorTransfer.verify(ledger: ledger, capabilities: await nodeCapabilities(ledger))
    }

    /// What the node reports about its data model and schema, after it proved to be the pinned network.
    private func nodeCapabilities(_ ledger: NativeXorTransfer.Ledger) async throws -> NativeXorTransfer.Capabilities {
        let network = ledger == .taira ? UniversalWalletRegistry.taira : UniversalWalletRegistry.nexus
        guard let origin = network.toriiBaseURL, origin.absoluteString == ledger.origin,
              network.chainDiscriminant == ledger.prefix else { throw IrohaToriiRouteError.invalidBaseURL }
        let identity: IrohaPaymentCapabilities = try await get(origin.appendingPathComponent("v1/accounts/capabilities"))
        guard identity.networkID == ledger.genesis, identity.networkPrefix == ledger.prefix else {
            throw ConvenienceError(error: "Unexpected SORA network")
        }
        // An address is written in the format of the ledger's data model. Never send one the node would read otherwise.
        return try await get(origin.appendingPathComponent("v1/node/capabilities"))
    }

    func health(baseURL: String? = nil) async throws -> Data {
        try await transport.perform(urlRequest(url: try IrohaToriiRoutes.healthURL(baseURL: resolvedBaseURL(baseURL))))
    }

    func accounts(
        baseURL: String? = nil,
        limit: Int? = nil,
        cursor: String? = nil
    ) async throws -> IrohaAccountListResponse {
        try await get(
            try IrohaToriiRoutes.accountsURL(
                baseURL: resolvedBaseURL(baseURL),
                limit: limit,
                cursor: cursor
            )
        )
    }

    func account(
        accountID: String,
        baseURL: String? = nil,
        network: UniversalWalletRegistry.IrohaNetwork = UniversalWalletRegistry.taira
    ) async throws -> IrohaAccountListItem {
        let url = try IrohaToriiRoutes.accountURL(
            accountID: normalizeWalletAccountID(accountID, network: network),
            baseURL: resolvedBaseURL(baseURL, network: network)
        )
        try await verifyReadNetwork(network, baseURL: baseURL)
        return try await get(url)
    }

    // Verify the deployment before sending an account address or payment to Torii.
    func verifyXorTerms(ledger: NativeXorTransfer.Ledger) async throws {
        let network = ledger == .taira ? UniversalWalletRegistry.taira : UniversalWalletRegistry.nexus
        guard let origin = network.toriiBaseURL, origin.absoluteString == ledger.origin else {
            throw IrohaToriiRouteError.invalidBaseURL
        }
        try await verifyPaymentNetwork(ledger)
        let definition = try await assetDefinition(selector: ledger.xor, baseURL: ledger.origin)
        guard definition.id == ledger.xor, definition.alias == "xor#universal", definition.spec?.scale == 9 else {
            throw IrohaToriiRouteError.invalidAsset
        }
        let parameters: NativeXorTransfer.Parameters = try await get(origin.appendingPathComponent("v1/parameters"))
        try NativeXorTransfer.verify(ledger: ledger, parameters: parameters)
    }

    func paymentFee(ledger: NativeXorTransfer.Ledger, accountID: String) async throws -> NativeXorTransfer.Fee {
        guard ledger.recordsKeys else { return .transfer }
        do {
            let account: NativeXorTransfer.Account = try await get(
                IrohaToriiRoutes.accountURL(accountID: accountID, baseURL: ledger.origin)
            )
            return NativeXorTransfer.fee(ledger: ledger, account: account)
        } catch UniversalWalletHTTPTransportError.httpStatusCode(404, _) {
            return NativeXorTransfer.fee(ledger: ledger, account: nil)
        }
    }

    func accountAssets(
        accountID: String,
        baseURL: String? = nil,
        limit: Int? = nil,
        cursor: String? = nil,
        network: UniversalWalletRegistry.IrohaNetwork = UniversalWalletRegistry.taira
    ) async throws -> IrohaAccountAssetListResponse {
        let url = try IrohaToriiRoutes.accountAssetsURL(
            accountID: normalizeWalletAccountID(accountID, network: network),
            baseURL: resolvedBaseURL(baseURL, network: network),
            limit: limit,
            cursor: cursor
        )
        try await verifyReadNetwork(network, baseURL: baseURL)
        return try await get(url)
    }

    func accountHistory(
        accountID: String,
        baseURL: String? = nil,
        limit: Int? = nil,
        cursor: String? = nil,
        filter: String? = nil,
        network: UniversalWalletRegistry.IrohaNetwork = UniversalWalletRegistry.taira
    ) async throws -> IrohaAccountHistoryResponse {
        let url = try IrohaToriiRoutes.accountHistoryURL(
            accountID: normalizeWalletAccountID(accountID, network: network),
            baseURL: resolvedBaseURL(baseURL, network: network),
            limit: limit,
            cursor: cursor,
            filter: filter
        )
        try await verifyReadNetwork(network, baseURL: baseURL)
        return try await get(url)
    }

    func assetDefinitions(baseURL: String? = nil) async throws -> IrohaAssetDefinitionListResponse {
        try await assetDefinitions(baseURL: baseURL, limit: nil, cursor: nil)
    }

    func assetDefinitions(
        baseURL: String? = nil,
        limit: Int? = nil,
        cursor: String? = nil
    ) async throws -> IrohaAssetDefinitionListResponse {
        try await get(
            try IrohaToriiRoutes.assetDefinitionsURL(
                baseURL: resolvedBaseURL(baseURL),
                limit: limit,
                cursor: cursor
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

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        try decode(try await transport.perform(urlRequest(url: url)))
    }

    private func verifyReadNetwork(_ network: UniversalWalletRegistry.IrohaNetwork, baseURL: String?) async throws {
        guard network == UniversalWalletRegistry.taira || network == UniversalWalletRegistry.nexus,
              baseURL == nil || baseURL == network.toriiBaseURL?.absoluteString else {
            throw IrohaToriiRouteError.invalidBaseURL
        }
        let ledger: NativeXorTransfer.Ledger = network == UniversalWalletRegistry.taira ? .taira : .minamoto
        try NativeXorTransfer.verifyReads(ledger: ledger, capabilities: await nodeCapabilities(ledger))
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
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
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
