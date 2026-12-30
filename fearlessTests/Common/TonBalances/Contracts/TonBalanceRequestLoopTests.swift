import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import XCTest
@testable import fearless

/// Runs the whole chain from the stored TON row to the TON service and back into the stored row.
@MainActor
final class TonBalanceRequestLoopTests: XCTestCase {
    func testOneTonRowLeadsToAFewRequestsAndThenSilence() async throws {
        let http = TonBalanceHTTP()
        defer { http.close() }
        try http.set("account", json: TonBalanceModels.accountJSON())
        try http.set("rates", json: ["rates": ["TON": TonBalanceModels.rates()]])
        try http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON()]])

        let ton = AssetModel(
            id: "TON", name: "Synthetic TON", symbol: "TON", precision: 9, isUtility: true, isNative: true,
            type: .normal, coingeckoPriceId: "ton-loop-" + UUID().uuidString
        )
        let chain = try TonBalanceModels.chain(assets: [ton], id: "-239")
        let store = ChainRepositoryFactory(storageFacade: SubstrateStorageTestFacade())
        let chains = AsyncAnyRepository(store.createAsyncRepository())
        let registry = StoredChainRegistry(store: store)
        await chains.save(models: [chain])

        let balances = EthereumBalanceRepository()
        let operations = EthereumBalanceOperations()
        let logger = EraPagingLogger()
        let events = AccountInfoEventProbe()
        let remote = TonRemoteBalanceFetchingImpl(
            chainRegistry: registry,
            repositoryWrapper: BalanceRepositoryCacheWrapper(
                logger: logger, repository: AnyDataProviderRepository(balances), operationManager: operations
            ),
            jettonInjector: TonJettonInjectorImpl(chainModelRepository: chains, eventCenter: events, logger: logger),
            sessionConfiguration: http.configuration()
        )
        let suite = "TonBalanceRequestLoop." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let wallet = TonBalanceModels.wallet(chainId: "-239")
        let initialScan = "portfolio.discovery.initial:" + wallet.metaId
        UserDefaults.standard.set(true, forKey: initialScan)
        defer { UserDefaults.standard.removeObject(forKey: initialScan) }
        let scheduler = DailyAssetDiscoveryScheduler(userDefaults: defaults)
        scheduler.markAttempt(walletId: wallet.metaId)
        let observer = WalletAssetsObserverImpl(
            wallet: wallet,
            chainRegistry: registry,
            assetDiscoveryService: AssetDiscoveryServiceAdapter(accountInfoRemote: remote, userDefaults: defaults),
            eventCenter: events,
            logger: logger,
            userDefaultsStorage: InMemorySettingsManager(),
            chainCatalog: RepositoryAssetDiscoveryChainCatalog(chainRepository: chains),
            dailyDiscoveryScheduler: scheduler
        )

        observer.setup()
        let requests = await requestsUntilQuiet(http, limit: 60)
        observer.throttle()
        await operations.drain()
        operations.close()

        // One scan is an account, a jettons and a rates request. The first scan stores the found
        // jetton, which starts one more scan, and that scan has nothing left to store.
        XCTAssertGreaterThanOrEqual(requests, 3)
        XCTAssertLessThanOrEqual(requests, 9)
        let stored = try await chains.fetch(by: "-239", options: RepositoryFetchOptions())
        XCTAssertEqual(Set(stored?.assets.map(\.id) ?? []), ["TON", TonBalanceModels.tokenRoot])
        XCTAssertFalse(balances.rows.isEmpty)
    }

    /// Returns the request count once no request was made for two seconds, or once it passes the limit.
    private func requestsUntilQuiet(_ http: TonBalanceHTTP, limit: Int) async -> Int {
        let deadline = Date().addingTimeInterval(60)
        var last = 0
        var changed = Date()
        while Date() < deadline {
            let count = http.requests.count
            if count > limit { return count }
            if count != last {
                last = count
                changed = Date()
            } else if count > 0, Date().timeIntervalSince(changed) > 2 {
                return count
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return last
    }
}

/// Delivers stored chains the way `ChainRegistry` does, from the same kind of provider.
private final class StoredChainRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    private let provider: StreamableProvider<ChainModel>

    init(store: ChainRepositoryFactory) {
        let repository = store.createRepository()
        let observable = CoreDataContextObservable(
            service: store.storageFacade.databaseService, mapper: repository.dataMapper, predicate: { _ in true }
        )
        observable.start { _ in }
        provider = StreamableProvider(
            source: AnyStreamableSource(EmptyStreamableSource<ChainModel>()),
            repository: AnyDataProviderRepository(repository),
            observable: AnyDataProviderRepositoryObservable(observable),
            operationManager: OperationManager()
        )
    }

    override func getTonApiClientFactory() throws -> TonAPIClientFactory {
        throw ChainRegistryError.connectionUnavailable
    }

    override func chainsSubscribe(
        _ target: AnyObject,
        runningInQueue: DispatchQueue,
        updateClosure: @escaping ([DataProviderChange<ChainModel>]) -> Void
    ) {
        provider.addObserver(
            target,
            deliverOn: runningInQueue,
            executing: updateClosure,
            failing: { _ in },
            options: StreamableProviderObserverOptions(
                alwaysNotifyOnRefresh: false, waitsInProgressSyncOnAdd: false, refreshWhenEmpty: false
            )
        )
    }

    override func chainsUnsubscribe(_ target: AnyObject) { provider.removeObserver(target) }
}
