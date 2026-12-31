import Foundation
import HTTPTypes
import OpenAPIRuntime
import TonAPI
import BigInt
import RobinHood
import SSFModels
import TonSwift

enum TonRemoteBalanceFetchingError: Error {
    case missingAccount
    case balanceError
    case jettonNotFound
    case utilityNotFound
}

/// TON balance requests on their way to the service.
///
/// Four parts of the app read the same wallet's TON balances right after an unlock. tonapi.io refuses such a burst
/// (429), and a refused account request left the wallet without its TON balance. So callers that ask the same
/// question at the same time share one request, and a refused one is sent again after a pause.
final class TonBalanceReads: @unchecked Sendable {
    typealias Reply = (response: HTTPResponse, data: Data?)

    static let shared = TonBalanceReads()

    private struct Read {
        let id: UUID
        let task: Task<Void, Never>
        var callers: [UUID: CheckedContinuation<Reply, Error>] = [:]
    }

    private let pauses: [TimeInterval]
    private let lock = NSLock()
    private var reads: [String: Read] = [:]

    /// - Parameter pauses: Seconds to wait before each further try of a refused request.
    init(pauses: [TimeInterval] = [2, 4, 8]) {
        self.pauses = pauses
    }

    func callerCount(for key: String) -> Int {
        lock.withLock { reads[key]?.callers.count ?? 0 }
    }

    /// A cancelled caller leaves at once. The request itself stops when its last caller has left.
    func reply(
        for key: String,
        retriesRefused: Bool,
        request: @escaping @Sendable() async throws -> Reply
    ) async throws -> Reply {
        let caller = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let joined: Bool = lock.withLock {
                    guard !Task.isCancelled else { return false }
                    var read = reads[key] ?? start(key, pauses: retriesRefused ? pauses : [], request: request)
                    read.callers[caller] = continuation
                    reads[key] = read
                    return true
                }
                if !joined { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            leave(key, caller: caller)
        }
    }

    /// Called with the lock held, which `finish` waits for.
    private func start(
        _ key: String,
        pauses: [TimeInterval],
        request: @escaping @Sendable() async throws -> Reply
    ) -> Read {
        let id = UUID()
        let task = Task {
            let result: Result<Reply, Error>
            do {
                result = try await .success(Self.send(request, pauses: pauses))
            } catch {
                result = .failure(error)
            }
            finish(key, id: id, result: result)
        }
        return Read(id: id, task: task)
    }

    private func finish(_ key: String, id: UUID, result: Result<Reply, Error>) {
        let callers = lock.withLock { () -> [CheckedContinuation<Reply, Error>] in
            guard let read = reads[key], read.id == id else { return [] }
            reads[key] = nil
            return Array(read.callers.values)
        }
        callers.forEach { $0.resume(with: result) }
    }

    private func leave(_ key: String, caller: UUID) {
        let continuation = lock.withLock { () -> CheckedContinuation<Reply, Error>? in
            guard let continuation = reads[key]?.callers.removeValue(forKey: caller) else { return nil }
            if reads[key]?.callers.isEmpty == true {
                reads.removeValue(forKey: key)?.task.cancel()
            }
            return continuation
        }
        continuation?.resume(throwing: CancellationError())
    }

    private static func send(
        _ request: @Sendable() async throws -> Reply,
        pauses: [TimeInterval]
    ) async throws -> Reply {
        for pause in pauses {
            let reply = try await request()
            guard reply.response.status.code == 429 else { return reply }
            // Phones share the app's allowance, so they must not all come back at the same moment.
            try await Task.sleep(nanoseconds: UInt64(pause * Double.random(in: 1 ... 1.25) * 1_000_000_000))
        }
        return try await request()
    }
}

/// Sends the balance requests of a TON client through `TonBalanceReads`.
struct TonBalanceReadTransport: ClientTransport {
    let network: TonAPIURLSessionTransport
    let reads: TonBalanceReads
    let retriesRefused: Bool

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard request.method == .get, body == nil, let path = request.path else {
            return try await network.send(request, body: body, baseURL: baseURL, operationID: operationID)
        }
        let reply = try await reads.reply(
            for: baseURL.absoluteString + " " + path,
            retriesRefused: retriesRefused
        ) { [network] in
            let (response, body) = try await network.send(
                request, body: nil, baseURL: baseURL, operationID: operationID
            )
            guard let body else { return (response, nil) }
            let data = try await Data(collecting: body, upTo: TonAPITransportPolicy.maximumResponseBytes)
            return (response, data)
        }
        return (reply.response, reply.data.map { HTTPBody($0) })
    }
}

final actor TonRemoteBalanceFetchingImpl: AccountInfoRemoteService {
    private let chainRegistry: ChainRegistryProtocol
    private let repositoryWrapper: BalanceRepositoryCacheWrapper
    private let jettonInjector: TonJettonInjector
    private let sessionConfiguration: URLSessionConfiguration?
    private let reads: TonBalanceReads
    private let indexer: TonIndexerBalanceReading?

    /// - Parameter indexer: The owner's index, asked before tonapi.io for the coin and after it for the jettons.
    init(
        chainRegistry: ChainRegistryProtocol,
        repositoryWrapper: BalanceRepositoryCacheWrapper,
        jettonInjector: TonJettonInjector,
        sessionConfiguration: URLSessionConfiguration? = nil,
        reads: TonBalanceReads = .shared,
        indexer: TonIndexerBalanceReading? = nil
    ) {
        self.chainRegistry = chainRegistry
        self.repositoryWrapper = repositoryWrapper
        self.jettonInjector = jettonInjector
        self.sessionConfiguration = sessionConfiguration
        self.reads = reads
        self.indexer = indexer
    }

    func fetchAccountInfos(
        for chain: ChainModel,
        wallet: MetaAccountModel
    ) async throws -> [ChainAssetId: AccountInfo?] {
        guard let accountId = wallet.fetch(for: chain.accountRequest())?.accountId else {
            throw TonRemoteBalanceFetchingError.missingAccount
        }
        let address = try Self.rawAddress(accountId, chain: chain, wallet: wallet)

        let chainAssets = chain.chainAssets.divide { chainAsset in
            chainAsset.tonAssetType == .normal
        }

        guard let normal = chainAssets.slice.first else {
            throw TonRemoteBalanceFetchingError.utilityNotFound
        }

        let chainAccountInfos = try await getChainAccountInfos(
            normal: normal,
            accountId: accountId,
            address: address,
            currency: wallet.selectedCurrency,
            known: chain.chainAssets
        )
        let normalBalance = chainAccountInfos.normal
        guard case let .success(jettonBalances) = chainAccountInfos.jettons else {
            // The coin's balance is fresh even when the jetton list could not be read. Leave the jettons out
            // instead of reporting them as zero.
            throw IncompleteAccountInfosError(
                accountInfos: [normal.chainAssetId: Optional(normalBalance)],
                unreadChainAssetIds: Set(chainAssets.remainder.map(\.chainAssetId))
            )
        }

        let fetchedJettonsAccountInfos = createJettonsAccountInfos(
            jettonBalances: jettonBalances,
            chain: chain
        )
        let jettonsAccountInfos = Self.reconcileKnownJettons(
            known: chainAssets.remainder,
            fetched: fetchedJettonsAccountInfos
        )
        let jettonsAccountInfoMap = Dictionary(
            uniqueKeysWithValues: jettonsAccountInfos.map { ($0.0.chainAssetId, $0.1) }
        )

        let cacheValue = [(normal, normalBalance)] + jettonsAccountInfos
        try? cache(cacheValue, accountId: accountId)

        let normalMap: [ChainAssetId: AccountInfo?] = [normal.chainAssetId: normalBalance]
        let union = normalMap.merging(jettonsAccountInfoMap, uniquingKeysWith: { current, _ in current })
        return union
    }

    func fetchAccountInfo(
        for chainAsset: ChainAsset,
        wallet: MetaAccountModel
    ) async throws -> AccountInfo? {
        guard let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
            throw TonRemoteBalanceFetchingError.missingAccount
        }
        let address = try Self.rawAddress(accountId, chain: chainAsset.chain, wallet: wallet)

        let accountInfo: AccountInfo?
        switch chainAsset.tonAssetType {
        case .normal:
            accountInfo = try await getAccountInfo(address: address, currency: wallet.selectedCurrency, chain: chainAsset.chain)
        case .jetton:
            let jettons = try await jettonBalances(
                address: address,
                currency: wallet.selectedCurrency,
                chain: chainAsset.chain,
                known: chainAsset.chain.chainAssets + [chainAsset]
            )
            guard let jetton = jettons.first(where: { jetton in
                let preferred = Self.preferredKnownJetton(
                    known: chainAsset.chain.chainAssets + [chainAsset],
                    master: jetton.item.jettonInfo.address,
                    wallet: jetton.item.walletAddress
                )
                if let preferred { return preferred.assetKey == chainAsset.assetKey }
                return (try? TonSwift.Address.parse(chainAsset.asset.id)) == jetton.item.jettonInfo.address
            }) else {
                // A successful all-Jettons response is authoritative. An
                // omitted known master has a zero balance; transport and decode
                // failures throw above and therefore retain the cached value.
                accountInfo = AccountInfo(ethBalance: .zero)
                break
            }
            accountInfo = AccountInfo(ethBalance: jetton.quantity)
        case .none:
            accountInfo = nil
        }

        let cacheValue = [(chainAsset, accountInfo)]
        try? cache(cacheValue, accountId: accountId)
        return accountInfo
    }

    func fetchAccountInfos(
        for chainAssets: [ChainAsset],
        wallet: MetaAccountModel
    ) async throws -> [ChainAssetKey: AccountInfo?] {
        let chainAssets = chainAssets.divide { chainAsset in
            chainAsset.tonAssetType == .normal
        }

        guard let normal = chainAssets.slice.first else {
            throw TonRemoteBalanceFetchingError.utilityNotFound
        }

        guard let accountId = wallet.fetch(for: normal.chain.accountRequest())?.accountId else {
            throw TonRemoteBalanceFetchingError.missingAccount
        }

        let owner = try Self.rawAddress(accountId, chain: normal.chain, wallet: wallet)
        let address = try TonSwift.Address.parse(raw: owner).toString(testOnly: Self.isTestnet(normal.chain), bounceable: false)
        let chainAccountInfos = try await getChainAccountInfos(
            normal: normal,
            accountId: accountId,
            address: address,
            currency: wallet.selectedCurrency,
            known: normal.chain.chainAssets + chainAssets.remainder
        )
        let normalBalance = chainAccountInfos.normal
        guard case let .success(jettonBalances) = chainAccountInfos.jettons else {
            throw IncompleteAccountInfosError(
                accountInfos: [normal.chainAssetId: Optional(normalBalance)],
                unreadChainAssetIds: Set(chainAssets.remainder.map(\.chainAssetId))
            )
        }
        let requestedAssetKeys = Set(chainAssets.remainder.map(\.assetKey))

        let fetchedJettonsAccountInfos = createJettonsAccountInfos(
            jettonBalances: jettonBalances,
            chain: normal.chain,
            known: chainAssets.remainder
        ).filter { requestedAssetKeys.contains($0.0.assetKey) }
        let jettonsAccountInfos = Self.reconcileKnownJettons(
            known: chainAssets.remainder,
            fetched: fetchedJettonsAccountInfos
        )
        let cacheValue = [(normal, normalBalance)] + jettonsAccountInfos
        try? cache(cacheValue, accountId: accountId)

        let jettonsAccountInfoMap: [ChainAssetKey: AccountInfo?] = Dictionary(
            uniqueKeysWithValues: jettonsAccountInfos.map { ($0.0.uniqueKey(accountId: accountId), Optional($0.1)) }
        )

        let normalKey = normal.uniqueKey(accountId: accountId)
        let normalMap: [ChainAssetKey: AccountInfo?] = [normalKey: normalBalance]
        let union = normalMap.merging(jettonsAccountInfoMap, uniquingKeysWith: { current, _ in current })
        return union
    }

    private static func rawAddress(_ id: Data, chain: ChainModel, wallet: MetaAccountModel) throws -> String {
        // Universal wallets persist the Ed25519 key as their account id. TonAPI needs the contract hash.
        if let response = wallet.fetch(for: chain.accountRequest()), response.isChainAccount,
           id == response.publicKey {
            return try TonAddressCodec.v4R2AccountHash(publicKey: response.publicKey).asTonAddress().toRaw()
        }
        return try id.asTonAddress().toRaw()
    }

    private static func isTestnet(_ chain: ChainModel) -> Bool {
        UniversalWalletChainAccountSupport.chainId(chain.chainId, matches: TonChainSelection.testnetChainId)
    }

    private func getTonRates(
        currency: Currency,
        chain: ChainModel
    ) async throws -> [String: Components.Schemas.TokenRates] {
        guard !Self.isTestnet(chain) else { return [:] }
        // The balance waits for this answer, so a refused price is left to the next scan.
        let tonAPIClient = try client(for: chain, retriesRefused: false)

        let response = try await tonAPIClient.getRates(
            query: .init(tokens: "TON", currencies: currency.id.uppercased())
        )

        let entity = try response.ok.body.json
        return entity.rates.additionalProperties
    }

    private func createJettonsAccountInfos(
        jettonBalances: [TonJettonBalance],
        chain: ChainModel,
        known: [ChainAsset] = []
    ) -> [(ChainAsset, AccountInfo)] {
        let jettonsAccountInfo: [(ChainAsset, AccountInfo)] = jettonBalances.map { jetton in
            let asset = AssetModel(
                id: jetton.item.jettonInfo.address.toRaw(),
                name: jetton.item.jettonInfo.name,
                symbol: jetton.item.jettonInfo.symbol ?? jetton.item.jettonInfo.name,
                precision: UInt16(jetton.item.jettonInfo.fractionDigits),
                icon: jetton.item.jettonInfo.imageURL,
                price: Decimal(string: jetton.priceData.first?.price ?? ""),
                fiatDayChange: jetton.priceData.first?.fiatDayChange,
                currencyId: jetton.item.jettonInfo.address.toRaw(),
                existentialDeposit: nil,
                color: nil,
                isUtility: false,
                isNative: false,
                staking: nil,
                purchaseProviders: nil,
                type: .xcm,
                ethereumType: nil,
                priceProvider: nil,
                coingeckoPriceId: jetton.priceData.first?.coingeckoPriceId
            )
            let discoveredChainAsset = ChainAsset(chain: chain, asset: asset)
            let existingChainAsset = Self.preferredKnownJetton(
                known: chain.chainAssets + known,
                master: jetton.item.jettonInfo.address,
                wallet: jetton.item.walletAddress
            )
            let chainAsset = existingChainAsset ?? discoveredChainAsset

            if let verification = jetton.item.jettonInfo.verification, existingChainAsset == nil ||
                AssetTrustResolver.metadataTrust(for: chainAsset).provenance != .registry {
                TonJettonMetadataTrust.apply(to: discoveredChainAsset, verification: verification)
            }
            return (chainAsset, AccountInfo(ethBalance: jetton.quantity))
        }
        return jettonsAccountInfo
    }

    /// The coin and the jettons are separate requests. The coin's balance is cached as soon as it arrives, because
    /// a refused jetton list can take many seconds. A failed jetton list is returned as a failure, so that the
    /// caller can still use the coin's balance.
    private func getChainAccountInfos(
        normal: ChainAsset,
        accountId: AccountId,
        address: String,
        currency: Currency,
        known: [ChainAsset]
    ) async throws -> (normal: AccountInfo, jettons: Result<[TonJettonBalance], Error>) {
        let chain = normal.chain
        async let normalBalanceTask = getAccountInfo(address: address, currency: currency, chain: chain)
        async let jettonBalancesTask = jettonBalances(address: address, currency: currency, chain: chain, known: known)
        let normalBalance = try await normalBalanceTask
        try? cache([(normal, normalBalance)], accountId: accountId)
        do {
            let jettonBalances = try await jettonBalancesTask
            return (normalBalance, .success(jettonBalances))
        } catch {
            try Task.checkCancellation()
            return (normalBalance, .failure(error))
        }
    }

    private func getAccountInfo(
        address: String,
        currency: Currency,
        chain: ChainModel
    ) async throws -> AccountInfo {
        if let toncoin = await indexedAmounts(of: address, chain: chain)?.toncoin {
            // tonapi.io still has the price, which the balance does not wait for.
            Task { await self.refreshTonPrice(currency: currency, chain: chain) }
            return AccountInfo(ethBalance: toncoin)
        }
        let tonAPIClient = try client(for: chain, retriesRefused: true)

        async let response = try tonAPIClient.getAccount(.init(path: .init(account_id: address)))
        async let rates = try getTonRates(currency: currency, chain: chain)

        let account = try TonAccount(account: try await response.ok.body.json)
        guard account.address == (try TonSwift.Address.parse(address)) else {
            throw TonRemoteBalanceFetchingError.balanceError
        }
        let stringBalance = String(account.balance)
        guard let balance = BigUInt(string: stringBalance) else {
            throw TonRemoteBalanceFetchingError.balanceError
        }

        // The price is only shown beside the balance. A refused or failed price request must not hide a
        // balance the service did return.
        let ratesValue = (try? await rates) ?? [:]
        try Task.checkCancellation()

        if let tonRates = ratesValue["TON"] {
            let tonPriceData = mapJettonRates(rates: tonRates, currency: currency)
            await jettonInjector.inject(tonPriceData: tonPriceData, chainId: chain.chainId)
        }

        let accountInfo = AccountInfo(ethBalance: balance)
        return accountInfo
    }

    private func getAccountJettonsBalances(
        address: String,
        currency: Currency,
        chain: ChainModel
    ) async throws -> [TonJettonBalance] {
        let tonAPIClient = try client(for: chain, retriesRefused: true)

        let response = try await tonAPIClient.getAccountJettonsBalances(
            path: .init(account_id: address),
            query: .init(currencies: currency.id.uppercased())
        )

        let balances = try response.ok.body.json.balances

        let jettons: [TonJettonBalance] = try balances.map { jetton in
            guard let quantity = BigUInt(jetton.balance) else {
                throw TonRemoteBalanceFetchingError.balanceError
            }
            let walletAddress = try TonSwift.Address.parse(jetton.wallet_address.address)
            let jettonInfo = try TonJettonInfo(jettonPreview: jetton.jetton)
            let jettonItem = TonJettonItem(jettonInfo: jettonInfo, walletAddress: walletAddress)
            let rates = Self.isTestnet(chain) ? [] : mapJettonRates(rates: jetton.price, currency: currency)
            return TonJettonBalance(
                item: jettonItem,
                quantity: quantity,
                priceData: rates
            )
        }

        guard Set(jettons.map { $0.item.jettonInfo.address.toRaw() }).count == jettons.count,
              Set(jettons.map { $0.item.walletAddress.toRaw() }).count == jettons.count else {
            throw TonRemoteBalanceFetchingError.balanceError
        }
        Task {
            await jettonInjector.inject(jettonItems: jettons, chainId: chain.chainId)
        }

        return jettons
    }

    /// The released catalog used the owner's Jetton-wallet address. Keep that
    /// existing row funded when both it and a newer master-ID row are present.
    /// Match only addresses supplied together by this owner's response; never
    /// infer aliases from symbols or publish owner-specific IDs as new assets.
    static func preferredKnownJetton(
        known: [ChainAsset], master: TonSwift.Address, wallet: TonSwift.Address
    ) -> ChainAsset? {
        let candidates = known.filter { !$0.asset.isUtility }.sorted { $0.asset.id < $1.asset.id }
        return candidates.first { (try? TonSwift.Address.parse($0.asset.id)) == wallet } ??
            candidates.first { (try? TonSwift.Address.parse($0.asset.id)) == master }
    }

    /// Reconciles an authoritative successful response with the catalog known
    /// at request time. Only success may synthesize zero; callers never invoke
    /// this helper on endpoint/decode failure, preserving last-known balances.
    static func reconcileKnownJettons(
        known: [ChainAsset],
        fetched: [(ChainAsset, AccountInfo)]
    ) -> [(ChainAsset, AccountInfo)] {
        let fetchedKeys = Set(fetched.map { $0.0.assetKey })
        let omittedZeros = Dictionary(grouping: known, by: \.assetKey)
            .compactMapValues(\.first)
            .values
            .filter { !fetchedKeys.contains($0.assetKey) }
            .map { ($0, AccountInfo(ethBalance: .zero)) }

        return fetched + omittedZeros
    }

    private func mapJettonRates(
        rates: Components.Schemas.TokenRates?,
        currency: Currency
    ) -> [PriceData] {
        let currencyKey = currency.id.uppercased()
        guard let price = rates?.prices?.additionalProperties[currencyKey] else {
            return []
        }
        let fiatDayChangeString = rates?.diff_24h?.additionalProperties[currencyKey]
        let fiatDayChangeDecimal = Self.parseFiatDayChangePercent(fiatDayChangeString)
        let priceData = PriceData(
            currencyId: currency.id,
            priceId: "",
            price: String(price),
            // Keep day change in percentage units to match PriceData semantics across the app.
            fiatDayChange: fiatDayChangeDecimal,
            coingeckoPriceId: nil
        )
        return [priceData]
    }

    private func cache(
        _ cache: [(ChainAsset, AccountInfo?)],
        accountId: AccountId?
    ) throws {
        guard let accountId else {
            return
        }

        let transform = try cache.map {
            let storagePath = $0.0.storagePath

            let localKey = try LocalStorageKeyFactory().createFromStoragePath(
                storagePath,
                chainAssetKey: $0.0.uniqueKey(accountId: accountId)
            )
            return (localKey, $0.1 ?? nil)
        }
        let map = Dictionary(uniqueKeysWithValues: transform)
        try repositoryWrapper.save(map: map)
    }
}

extension TonRemoteBalanceFetchingImpl {
    private func client(for chain: ChainModel, retriesRefused: Bool) throws -> Client {
        let network = TonAPIURLSessionTransport(configuration: sessionConfiguration)
        return try clientFactory(for: chain).tonAPIClient(
            transport: TonBalanceReadTransport(network: network, reads: reads, retriesRefused: retriesRefused)
        )
    }

    private func clientFactory(for chain: ChainModel) throws -> TonAPIClientFactory {
        let baseURL = try ChainRegistry.tonAPIBaseURL(for: chain)
        if let configured = try? chainRegistry.getTonApiClientFactory(), configured.serverURL == baseURL {
            return configured
        }
        return TonAPIClientFactory(tonAPIURL: baseURL, token: "")
    }

    static func parseFiatDayChangePercent(_ rawValue: String?) -> Decimal {
        let normalized = rawValue?
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: "\u{2212}", with: "-")
        return Decimal(string: normalized ?? "0") ?? .zero
    }

    /// The reader for the token details page, which asks the network for one asset.
    static func forDetailsPage(chainRegistry: ChainRegistryProtocol) -> TonRemoteBalanceFetchingImpl {
        let accountInfoRepository = SubstrateRepositoryFactory(storageFacade: UserDataStorageFacade.shared)
            .createAccountInfoStorageItemRepository()
        return TonRemoteBalanceFetchingImpl(
            chainRegistry: chainRegistry,
            repositoryWrapper: BalanceRepositoryCacheWrapper(
                logger: Logger.shared,
                repository: accountInfoRepository,
                operationManager: OperationManagerFacade.sharedManager
            ),
            jettonInjector: TonJettonInjectorImpl(
                chainModelRepository: AsyncAnyRepository(ChainRepositoryFactory().createAsyncRepository()),
                eventCenter: EventCenter.shared,
                logger: Logger.shared
            ),
            indexer: TonIndexerBalances.shared
        )
    }
}

// MARK: - The owner's index

private extension TonRemoteBalanceFetchingImpl {
    /// Nothing, unless the wallet reads the mainnet through the app's own choice of service: a node the user picked is
    /// never replaced, and the index has no testnet.
    func indexedAmounts(of address: String, chain: ChainModel) async -> TonIndexedAmounts? {
        guard let indexer, UniversalWalletChainAccountSupport.chainId(chain.chainId, matches: TonChainSelection.mainnetChainId),
              let origin = try? ChainRegistry.tonAPIBaseURL(for: chain),
              TonAPIClientFactory.reviewedSendNetwork(for: origin) == .mainnet,
              let account = try? TonSwift.Address.parse(address)
        else { return nil }
        return await indexer.amounts(of: account)
    }

    func refreshTonPrice(currency: Currency, chain: ChainModel) async {
        guard let rates = try? await getTonRates(currency: currency, chain: chain)["TON"] else { return }
        await jettonInjector.inject(
            tonPriceData: mapJettonRates(rates: rates, currency: currency), chainId: chain.chainId
        )
    }

    /// Only tonapi.io describes and prices jettons, so it is asked first. When it does not answer, the index still knows
    /// how much the account holds of the jettons that the app knows.
    func jettonBalances(
        address: String, currency: Currency, chain: ChainModel, known: [ChainAsset]
    ) async throws -> [TonJettonBalance] {
        do {
            return try await getAccountJettonsBalances(address: address, currency: currency, chain: chain)
        } catch {
            try Task.checkCancellation()
            guard let amounts = await indexedAmounts(of: address, chain: chain), amounts.listsEveryJetton else { throw error }
            return amounts.jettons.compactMap { jetton in
                Self.preferredKnownJetton(known: known, master: jetton.master, wallet: jetton.wallet).map { asset in
                    TonJettonBalance(
                        item: TonJettonItem(
                            jettonInfo: TonJettonInfo(master: jetton.master, known: asset.asset),
                            walletAddress: jetton.wallet
                        ),
                        quantity: jetton.amount,
                        priceData: []
                    )
                }
            }
        }
    }
}
