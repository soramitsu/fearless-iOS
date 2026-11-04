import Foundation
import RobinHood
import SSFModels
import SoraKeystore
import UIKit

protocol WalletAssetsObserver: ApplicationServiceProtocol {
    func update(wallet: MetaAccountModel)
    func updateVisibility(
        wallet: MetaAccountModel?,
        chainAssets: [ChainAsset]
    ) async -> MetaAccountModel
}

struct WalletAssetsObserverEnvironment {
    var launch: (@escaping () async -> Void) -> Void = { operation in
        Task { await operation() }
    }
}

final class WalletAssetsObserverImpl: WalletAssetsObserver {
    var wallet: MetaAccountModel
    private let chainRegistry: ChainRegistryProtocol
    let eventCenter: EventCenterProtocol
    private let assetDiscoveryService: AssetDiscoveryService
    private let logger: LoggerProtocol
    let userDefaultsStorage: SettingsManagerProtocol
    private let dailyDiscoveryScheduler: DailyAssetDiscoveryScheduler
    private let environment: WalletAssetsObserverEnvironment
    let chainCatalog: AssetDiscoveryChainCatalogProviding
    private var foregroundObserver: NSObjectProtocol?
    private let lifecycleLock = NSRecursiveLock()
    private var isActive = false

    private let walletAssetsObserverQueue = DispatchQueue(label: "co.jp.soramitsu.asset.observer.deliveryQueue")

    init(
        wallet: MetaAccountModel,
        chainRegistry: ChainRegistryProtocol,
        assetDiscoveryService: AssetDiscoveryService,
        eventCenter: EventCenterProtocol,
        logger: LoggerProtocol,
        userDefaultsStorage: SettingsManagerProtocol,
        chainCatalog: AssetDiscoveryChainCatalogProviding = RepositoryAssetDiscoveryChainCatalog(),
        dailyDiscoveryScheduler: DailyAssetDiscoveryScheduler = DailyAssetDiscoveryScheduler(),
        environment: WalletAssetsObserverEnvironment = WalletAssetsObserverEnvironment()
    ) {
        self.wallet = wallet
        self.chainRegistry = chainRegistry
        self.assetDiscoveryService = assetDiscoveryService
        self.eventCenter = eventCenter
        self.logger = logger
        self.userDefaultsStorage = userDefaultsStorage
        self.chainCatalog = chainCatalog
        self.dailyDiscoveryScheduler = dailyDiscoveryScheduler
        self.environment = environment
    }

    deinit {
        throttle()
    }

    // MARK: - WalletAssetsObserver

    func update(wallet: MetaAccountModel) {
        throttle()
        checkNewAccounts(for: wallet)
        self.wallet = wallet
        setup()
    }

    func updateVisibility(
        wallet: MetaAccountModel?,
        chainAssets: [ChainAsset]
    ) async -> MetaAccountModel {
        if let wallet {
            self.wallet = wallet
        }
        let targetWallet = self.wallet
        guard !Task.isCancelled else { return targetWallet }
        let requestedChains = chainAssets
            .map { $0.chain }
            .uniq(predicate: { $0.chainId })
        let optedInTestnetIds = Set(
            requestedChains.filter(\.isTestnet).map(\.chainId)
        )
        let chains: [ChainModel]
        do {
            let catalog = try await loadCompleteCatalog(wallet: targetWallet)
            chains = catalog.productionChains(
                wallet: targetWallet,
                optedInTestnetIds: optedInTestnetIds
            )
        } catch {
            guard !(error is CancellationError), !Task.isCancelled else { return targetWallet }
            logger.error("Asset discovery catalog fetch failed: \(error.localizedDescription)")
            // Preserve manual refresh for the requested rows when the complete
            // repository snapshot is temporarily unavailable. The incomplete
            // fallback never commits the irreversible hide migration marker.
            chains = requestedChains
        }
        let updatedWallet = await updateVisibility(
            for: chains,
            wallet: targetWallet,
            includeTestnets: optedInTestnetIds.isNotEmpty,
            trigger: .pullToRefresh
        )
        return updatedWallet
    }

    // MARK: - ApplicationServiceProtocol

    func setup() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        guard !isActive else { return }
        isActive = true
        eventCenter.add(observer: self)
        chainRegistry.chainsSubscribe(
            self,
            runningInQueue: walletAssetsObserverQueue
        ) { [weak self] changes in
            self?.handleChains(changes: changes, accounts: nil)
        }
        if foregroundObserver == nil {
            foregroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.triggerDailySweepIfDue()
            }
        }
        if !triggerInitialDiscoveryIfNeeded() {
            triggerDailySweepIfDue()
        }
    }

    func throttle() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        guard isActive else { return }
        isActive = false
        chainRegistry.chainsUnsubscribe(self)
        eventCenter.remove(observer: self)
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
            self.foregroundObserver = nil
        }
    }

    // MARK: - Private methods

    private func handleChains(changes: [DataProviderChange<ChainModel>], accounts: [ChainAccountModel]?) {
        let targetWallet = wallet
        environment.launch { [self] in
            let changedChains = changes.filter {
                switch $0 {
                case .insert, .update:
                    return true
                default:
                    return false
                }
            }.compactMap { $0.item }
            let catalogChains: [ChainModel]
            do {
                let catalog = try await loadCompleteCatalog(wallet: targetWallet)
                let catalogById = Dictionary(
                    uniqueKeysWithValues: catalog.chains.map { ($0.chainId, $0) }
                )
                // Prefer the complete persisted model, while retaining an event
                // row if notification delivery races the repository snapshot.
                catalogChains = changedChains.map { catalogById[$0.chainId] ?? $0 }
            } catch {
                logger.error("Asset discovery catalog fetch failed: \(error.localizedDescription)")
                catalogChains = changedChains
            }

            var chains = catalogChains.filter {
                !$0.isTestnet && targetWallet.fetch(for: $0.accountRequest()) != nil
            }
            if let accounts, accounts.isNotEmpty {
                chains = chains.filter { chain in
                    accounts.contains {
                        UniversalWalletChainAccountSupport.chainId(
                            $0.chainId,
                            matches: chain.accountRequest().chainId
                        )
                    }
                }
            }

            let scannedWallet = await updateVisibility(
                for: chains,
                wallet: targetWallet,
                trigger: .registryUpdated
            )
            finishDiscovery(wallet: scannedWallet)
        }
    }

    private func triggerDailySweepIfDue(now: Date = Date()) {
        let targetWallet = wallet
        guard dailyDiscoveryScheduler.isDue(walletId: targetWallet.metaId, now: now) else {
            return
        }

        dailyDiscoveryScheduler.markAttempt(walletId: targetWallet.metaId, now: now)

        environment.launch { [self] in
            do {
                let catalog = try await loadCompleteCatalog(wallet: targetWallet)
                let chains = dailyDiscoveryScheduler.eligibleChains(
                    from: catalog.chains,
                    wallet: targetWallet
                )
                guard chains.isNotEmpty else {
                    return
                }
                let scannedWallet = await updateVisibility(
                    for: chains,
                    wallet: targetWallet,
                    trigger: .dailySweep
                )
                finishDiscovery(wallet: scannedWallet)
            } catch {
                dailyDiscoveryScheduler.clearAttempt(walletId: targetWallet.metaId)
                logger.error("Asset discovery catalog fetch failed: \(error.localizedDescription)")
            }
        }
    }

    private func updateVisibility(
        for chains: [ChainModel],
        wallet scannedWallet: MetaAccountModel,
        includeTestnets: Bool = false,
        trigger: AssetDiscoveryTrigger
    ) async -> MetaAccountModel {
        guard !Task.isCancelled else { return scannedWallet }
        let result = await assetDiscoveryService.scan(
            wallet: scannedWallet,
            chains: chains,
            includeTestnets: includeTestnets,
            trigger: trigger
        )
        guard !Task.isCancelled else { return scannedWallet }
        updateCurrentWallet(
            with: result.accountInfosByChain,
            wallet: scannedWallet
        )
        return scannedWallet
    }

    @discardableResult
    private func triggerInitialDiscoveryIfNeeded() -> Bool {
        let targetWallet = wallet
        let key = ["portfolio.discovery.initial", targetWallet.metaId].joined(separator: ":")
        guard !UserDefaults.standard.bool(forKey: key) else {
            return false
        }
        UserDefaults.standard.set(true, forKey: key)
        environment.launch { [self] in
            do {
                let catalog = try await loadCompleteCatalog(wallet: targetWallet)
                let chains = catalog.productionChains(wallet: targetWallet)
                guard chains.isNotEmpty else {
                    // Registry updates will perform the initial scan once rows arrive.
                    UserDefaults.standard.removeObject(forKey: key)
                    return
                }
                let scannedWallet = await updateVisibility(
                    for: chains,
                    wallet: targetWallet,
                    trigger: .walletCreatedOrImported
                )
                finishDiscovery(wallet: scannedWallet)
            } catch {
                UserDefaults.standard.removeObject(forKey: key)
                logger.error("Asset discovery catalog fetch failed: \(error.localizedDescription)")
            }
        }
        return true
    }

    func scanAccountInfo(
        for accounts: [ChainAccountModel],
        wallet targetWallet: MetaAccountModel
    ) {
        environment.launch { [self] in
            do {
                let catalog = try await loadCompleteCatalog(wallet: targetWallet)
                let chains = catalog.productionChains(wallet: targetWallet).filter { chain in
                    accounts.contains {
                        UniversalWalletChainAccountSupport.chainId(
                            $0.chainId,
                            matches: chain.accountRequest().chainId
                        )
                    }
                }
                let scannedWallet = await updateVisibility(
                    for: chains,
                    wallet: targetWallet,
                    trigger: .accountAdded
                )
                finishDiscovery(wallet: scannedWallet)
            } catch {
                logger.error("Asset discovery catalog fetch failed: \(error.localizedDescription)")
            }
        }
    }
}

extension WalletAssetsObserverImpl: EventVisitorProtocol {
    func processChainSyncDidComplete(event: ChainSyncDidComplete) {
        // Chain sync events contain disabled rows that the live ChainRegistry
        // deliberately does not activate. Feed those rows into discovery
        // without changing their activation state.
        handleChains(
            changes: event.newOrUpdatedChains.map { .update(newItem: $0) },
            accounts: nil
        )
    }

    func processMetaAccountChanged(event: MetaAccountModelChangedEvent) {
        wallet = event.account
    }
}
