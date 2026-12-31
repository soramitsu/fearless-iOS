import Foundation
import HTTPTypes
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

/// Four parts of the app read the same balances right after an unlock.
final class TonBalanceReadsTests: XCTestCase {
    private let key = "https://ton.invalid /v2/accounts/a"

    func testCallersThatAskTogetherShareOneRequest() async throws {
        let reads = TonBalanceReads(pauses: [])
        let service = HeldTonService()
        let callers = startCallers(4, reads: reads, service: service)
        try await waitForCallers(4, reads: reads)
        await service.answer(status: 200)
        for caller in callers {
            let reply = try await caller.value
            XCTAssertEqual(reply.response.status.code, 200)
            XCTAssertEqual(reply.data, Data("answer".utf8))
        }
        let shared = await service.requests
        XCTAssertEqual(shared, 1)
        XCTAssertEqual(reads.callerCount(for: key), 0)

        // The answer is not kept: a later caller reads the service again.
        let later = startCallers(1, reads: reads, service: service)
        try await waitForCallers(1, reads: reads)
        await service.answer(status: 200)
        _ = try await later[0].value
        let total = await service.requests
        XCTAssertEqual(total, 2)
    }

    func testACancelledCallerLeavesAtOnceAndTheOthersStillGetTheAnswer() async throws {
        let reads = TonBalanceReads(pauses: [])
        let service = HeldTonService()
        let callers = startCallers(2, reads: reads, service: service)
        try await waitForCallers(2, reads: reads)
        callers[0].cancel()
        await assertCancelled(callers[0])
        XCTAssertEqual(reads.callerCount(for: key), 1)
        await service.answer(status: 200)
        let reply = try await callers[1].value
        XCTAssertEqual(reply.response.status.code, 200)
    }

    func testTheRequestStopsWhenItsLastCallerLeavesAndTheNextCallerStartsAnother() async throws {
        let reads = TonBalanceReads(pauses: [])
        let service = HeldTonService()
        let callers = startCallers(2, reads: reads, service: service)
        try await waitForCallers(2, reads: reads)
        callers.forEach { $0.cancel() }
        for caller in callers { await assertCancelled(caller) }
        XCTAssertEqual(reads.callerCount(for: key), 0)

        let next = startCallers(1, reads: reads, service: service)
        try await waitForCallers(1, reads: reads)
        await service.answer(status: 200)
        let reply = try await next[0].value
        XCTAssertEqual(reply.response.status.code, 200)
    }

    func testARefusedRequestIsSentAgainAndOnlyAsOftenAsAllowed() async throws {
        let cases: [(retries: Bool, statuses: [Int], expected: Int, requests: Int)] = [
            (true, [429, 429, 200], 200, 3),
            (true, [429, 429, 429, 200], 429, 3),
            (true, [503, 200], 503, 1),
            (false, [429, 200], 429, 1)
        ]
        for (retries, statuses, expected, requests) in cases {
            let reads = TonBalanceReads(pauses: [0, 0])
            let service = ScriptedTonService(statuses)
            let reply = try await reads.reply(for: key, retriesRefused: retries) { await service.next() }
            XCTAssertEqual(reply.response.status.code, expected)
            let count = await service.requests
            XCTAssertEqual(count, requests)
        }
    }

    func testAFailedRequestFailsEveryCaller() async throws {
        let reads = TonBalanceReads(pauses: [0])
        do {
            _ = try await reads.reply(for: key, retriesRefused: true) { throw URLError(.timedOut) }
            XCTFail("The request failed")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
        XCTAssertEqual(reads.callerCount(for: key), 0)
    }

    private func startCallers(
        _ count: Int, reads: TonBalanceReads, service: HeldTonService
    ) -> [Task<TonBalanceReads.Reply, Error>] {
        (0 ..< count).map { _ in
            Task { [key] in
                try await reads.reply(for: key, retriesRefused: true) { try await service.request() }
            }
        }
    }

    private func waitForCallers(_ count: Int, reads: TonBalanceReads) async throws {
        let deadline = Date().addingTimeInterval(30)
        while reads.callerCount(for: key) != count, Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(reads.callerCount(for: key), count)
    }

    private func assertCancelled(_ caller: Task<TonBalanceReads.Reply, Error>) async {
        do {
            _ = try await caller.value
            XCTFail("The caller was cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }
}

/// Answers only when told to. A cancelled request ends at once, as an HTTP request does.
private actor HeldTonService {
    private(set) var requests = 0
    private var status: Int?

    func answer(status: Int) { self.status = status }

    func request() async throws -> TonBalanceReads.Reply {
        requests += 1
        while true {
            try Task.checkCancellation()
            if let status {
                self.status = nil
                return (HTTPResponse(status: .init(code: status)), Data("answer".utf8))
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}

private actor ScriptedTonService {
    private var statuses: [Int]
    private(set) var requests = 0

    init(_ statuses: [Int]) { self.statuses = statuses }

    func next() -> TonBalanceReads.Reply {
        requests += 1
        return (HTTPResponse(status: .init(code: statuses.removeFirst())), nil)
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
