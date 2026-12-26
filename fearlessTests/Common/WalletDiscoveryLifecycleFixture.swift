import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import UIKit
import XCTest
@testable import fearless

actor WalletDiscoveryCatalogProbe: AssetDiscoveryChainCatalogProviding {
    var chains: [ChainModel]
    var complete: Bool
    var failure: Error?
    private var pending: [(CheckedContinuation<AssetDiscoveryChainCatalog, Error>, AssetDiscoveryChainCatalog)] = []
    private var onEnter: (() -> Void)?
    private(set) var requests = 0

    init(chains: [ChainModel], complete: Bool = true, failure: Error? = nil) {
        self.chains = chains
        self.complete = complete
        self.failure = failure
    }

    func replace(chains: [ChainModel], failure: Error? = nil) {
        self.chains = chains
        self.failure = failure
    }

    func hold(onEnter: @escaping () -> Void) {
        self.onEnter = onEnter
    }

    func releasePending() {
        let captured = pending
        pending.removeAll()
        onEnter = nil
        for (continuation, catalog) in captured {
            continuation.resume(returning: catalog)
        }
    }

    func fetchCatalog() async throws -> AssetDiscoveryChainCatalog {
        requests += 1
        if let failure {
            throw failure
        }
        let result = AssetDiscoveryChainCatalog(chains: chains, isComplete: complete)
        if let onEnter {
            return try await withCheckedThrowingContinuation { continuation in
                pending.append((continuation, result))
                onEnter()
            }
        }
        return result
    }
}

@MainActor
final class WalletDiscoveryLifecycleFixture {
    let wallet: MetaAccountModel
    let registry = AccountInfoRegistryProbe()
    let catalog: WalletDiscoveryCatalogProbe
    let scans = DiscoveryScanProbe()
    let events = AccountInfoEventProbe()
    let tasks = AccountInfoTaskProbe()
    let settings = InMemorySettingsManager()
    let defaults: UserDefaults
    let suite: String
    let scheduler: DailyAssetDiscoveryScheduler
    let observer: WalletAssetsObserverImpl
    private var wallets: [MetaAccountModel]

    init(chains: [ChainModel], complete: Bool = true, failure: Error? = nil, initialComplete: Bool = false, maximumNetworks: Int = 2) throws {
        wallet = AccountGenerator.generateMetaAccount()
        wallets = [wallet]
        suite = "WalletDiscoveryLifecycle." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        scheduler = DailyAssetDiscoveryScheduler(userDefaults: defaults, interval: 86400, maximumNetworks: maximumNetworks)
        catalog = WalletDiscoveryCatalogProbe(chains: chains, complete: complete, failure: failure)
        let tasks = tasks
        observer = WalletAssetsObserverImpl(
            wallet: wallet,
            chainRegistry: registry,
            assetDiscoveryService: scans,
            eventCenter: events,
            logger: EraPagingLogger(),
            userDefaultsStorage: settings,
            chainCatalog: catalog,
            dailyDiscoveryScheduler: scheduler,
            environment: WalletAssetsObserverEnvironment(launch: { tasks.launch($0) })
        )
        UserDefaults.standard.set(initialComplete, forKey: initialKey(wallet))
    }

    func initialKey(_ wallet: MetaAccountModel) -> String {
        "portfolio.discovery.initial:" + wallet.metaId
    }

    func setup() async {
        observer.setup()
        await tasks.drain()
    }

    func registryChanges(_ changes: [DataProviderChange<ChainModel>]) async throws {
        try XCTUnwrap(registry.delivery)(changes)
        await tasks.drain()
    }

    func foreground() async {
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await tasks.drain()
    }

    func track(_ wallet: MetaAccountModel) {
        wallets.append(wallet)
    }

    func cleanup() async {
        await catalog.releasePending()
        await tasks.drain()
        observer.throttle()
        defaults.removePersistentDomain(forName: suite)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where wallets.contains(where: { key.contains(":" + $0.metaId) }) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

@MainActor
class WalletDiscoveryLifecycleCase: XCTestCase {
    private var fixtures: [WalletDiscoveryLifecycleFixture] = []
    func fixture(chains: [ChainModel], complete: Bool = true, failure: Error? = nil, initialComplete: Bool = false) throws -> WalletDiscoveryLifecycleFixture {
        let result = try WalletDiscoveryLifecycleFixture(chains: chains, complete: complete, failure: failure, initialComplete: initialComplete)
        fixtures.append(result)
        return result
    }

    override func tearDown() async throws {
        for fixture in fixtures.reversed() {
            await fixture.cleanup()
        }
        fixtures.removeAll()
        try await super.tearDown()
    }
}
