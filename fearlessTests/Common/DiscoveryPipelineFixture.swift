import BigInt
import RobinHood
import SoraKeystore
import SSFModels
import XCTest
@testable import fearless

final class DiscoveryPipelineFixture {
    let wallet: MetaAccountModel
    let catalog: DiscoveryCatalogProbe
    let scans = DiscoveryScanProbe()
    let events = DiscoveryEventProbe()
    let observer: WalletAssetsObserverImpl
    private var walletIds: Set<String>

    init(
        chains: [ChainModel],
        complete: Bool = true,
        failure: Error? = nil,
        wallet: MetaAccountModel = AccountGenerator.generateMetaAccount()
    ) {
        self.wallet = wallet
        walletIds = [wallet.metaId]
        catalog = DiscoveryCatalogProbe(chains: chains, complete: complete, failure: failure)
        observer = WalletAssetsObserverImpl(
            wallet: wallet, chainRegistry: ChainRegistryProtocolStub(),
            assetDiscoveryService: scans, eventCenter: events, logger: EraPagingLogger(),
            userDefaultsStorage: InMemorySettingsManager(), chainCatalog: catalog
        )
    }

    deinit {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where
            walletIds.contains(where: { key.contains(":" + $0) }) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func refresh(_ assets: [ChainAsset], wallet: MetaAccountModel? = nil) async -> MetaAccountModel {
        if let wallet { walletIds.insert(wallet.metaId) }
        return await observer.updateVisibility(wallet: wallet, chainAssets: assets)
    }

    static func asset(
        _ id: String, name: String = "Discovery", rank: UInt16? = nil,
        disabled: Bool = false, testnet: Bool = false, utility: Bool = true, symbol: String = "TOK"
    ) -> ChainAsset {
        let asset = SendPresenterFixture.chainAsset(
            chainId: id, symbol: symbol, precision: 2, utility: utility
        ).asset
        let chain = ChainModel(
            rank: rank, disabled: disabled, chainId: id, paraId: nil, name: name,
            assets: [asset], xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            options: testnet ? [.testnet] : nil, iosMinAppVersion: nil, identityChain: nil
        )
        return ChainAsset(chain: chain, asset: asset)
    }

    func preference(_ asset: ChainAsset) -> AssetPreference {
        AssetVisibilityPreferenceStore.preference(walletId: wallet.metaId, assetKey: asset.assetKey)
    }

    func set(_ preference: AssetPreference, asset: ChainAsset) {
        AssetVisibilityPreferenceStore.setPreference(preference, walletId: wallet.metaId, assetKey: asset.assetKey)
    }
}

actor DiscoveryCatalogProbe: AssetDiscoveryChainCatalogProviding {
    let chains: [ChainModel]
    let complete: Bool
    let failure: Error?
    private var cancellationWait: (() -> Void)?
    func waitForCancellation(onEnter: @escaping () -> Void) { cancellationWait = onEnter }
    init(chains: [ChainModel], complete: Bool, failure: Error?) {
        self.chains = chains; self.complete = complete; self.failure = failure
    }

    func fetchCatalog() async throws -> AssetDiscoveryChainCatalog {
        if let cancellationWait {
            cancellationWait()
            try await Task.sleep(nanoseconds: 30_000_000_000)
        }
        if let failure { throw failure }
        return AssetDiscoveryChainCatalog(chains: chains, isComplete: complete)
    }
}

actor DiscoveryScanProbe: AssetDiscoveryService {
    struct Call {
        let walletId: String
        let chains: [ChainModel]
        var chainIds: [String] { chains.map(\.chainId) }
        let includeTestnets: Bool
        let trigger: AssetDiscoveryTrigger
    }

    var calls: [Call] = []
    func scan(
        wallet: MetaAccountModel, chains: [ChainModel], includeTestnets: Bool, trigger: AssetDiscoveryTrigger
    ) async -> AssetDiscoveryScanResult {
        calls.append(Call(
            walletId: wallet.metaId,
            chains: chains,
            includeTestnets: includeTestnets,
            trigger: trigger
        ))
        let entries = chains.map { chain in
            (chain, Dictionary(uniqueKeysWithValues: chain.chainAssets.map {
                ($0.chainAssetId, Optional(AccountInfo(ethBalance: 100)))
            }))
        }
        return AssetDiscoveryScanResult(
            trigger: trigger,
            accountInfosByChain: Dictionary(uniqueKeysWithValues: entries),
            failedChainIds: []
        )
    }
}

final class DiscoveryEventProbe: EventCenterProtocol {
    private let lock = NSLock()
    private var values: [AssetVisibilityPreferenceChangedEvent] = []
    var notifications: [AssetVisibilityPreferenceChangedEvent] {
        lock.lock(); defer { lock.unlock() }; return values
    }

    func notify(with event: EventProtocol) {
        guard let event = event as? AssetVisibilityPreferenceChangedEvent else { return }
        lock.lock(); values.append(event); lock.unlock()
    }

    func add(observer _: EventVisitorProtocol, dispatchIn _: DispatchQueue?) {}
    func remove(observer _: EventVisitorProtocol) {}
}
