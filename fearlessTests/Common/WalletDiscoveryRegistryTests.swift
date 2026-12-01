import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class WalletDiscoveryRegistryTests: WalletDiscoveryLifecycleCase {
    func testRegistryUpdateScansCompletePersistedModelWithoutChangingVisibility() async throws {
        let canonical = DiscoveryPipelineFixture.asset("same", rank: 1)
        let stale = DiscoveryPipelineFixture.asset("same")
        let f = try fixture(chains: [canonical.chain], initialComplete: true)
        f.scheduler.markAttempt(walletId: f.wallet.metaId)
        await f.setup()
        try await f.registryChanges([.update(newItem: stale.chain)])
        let calls = await f.scans.calls
        XCTAssertEqual(calls.first?.trigger, .registryUpdated)
        XCTAssertEqual(calls.first?.chains.first?.rank, canonical.chain.rank)
        XCTAssertEqual(AssetVisibilityPreferenceStore.preference(walletId: f.wallet.metaId, assetKey: canonical.assetKey), .auto)
    }

    func testRegistryUsesDeliveredModelWhenCatalogNotificationWinsRepositoryRace() async throws {
        let chain = DiscoveryPipelineFixture.asset("arriving").chain
        let f = try fixture(chains: [], initialComplete: true)
        f.scheduler.markAttempt(walletId: f.wallet.metaId)
        await f.setup()
        try await f.registryChanges([.insert(newItem: chain)])
        let calls = await f.scans.calls
        XCTAssertEqual(calls.first?.chainIds, [chain.chainId])
    }

    func testRegistryCatalogFailureStillRefreshesDeliveredProductionRow() async throws {
        let chain = DiscoveryPipelineFixture.asset("fallback").chain
        let f = try fixture(chains: [], failure: URLError(.cannotLoadFromNetwork), initialComplete: true)
        f.scheduler.markAttempt(walletId: f.wallet.metaId)
        await f.setup()
        try await f.registryChanges([.insert(newItem: chain)])
        let calls = await f.scans.calls
        XCTAssertEqual(calls.first?.chainIds, [chain.chainId])
        XCTAssertEqual(calls.first?.trigger, .registryUpdated)
    }

    func testRegistryIgnoresDeletedAndTestnetRowsInMixedDelivery() async throws {
        let production = DiscoveryPipelineFixture.asset("production").chain
        let testnet = DiscoveryPipelineFixture.asset("testnet", testnet: true).chain
        let f = try fixture(chains: [production, testnet], initialComplete: true)
        f.scheduler.markAttempt(walletId: f.wallet.metaId)
        await f.setup()
        try await f.registryChanges([.delete(deletedIdentifier: "removed"), .insert(newItem: production), .update(newItem: testnet)])
        let calls = await f.scans.calls
        XCTAssertEqual(calls.first?.chainIds, [production.chainId])
        XCTAssertEqual(calls.first?.includeTestnets, false)
    }

    func testChainSyncDiscoversDisabledRowsWithoutActivatingRegistry() async throws {
        let chain = DiscoveryPipelineFixture.asset("disabled-sync", disabled: true).chain
        let f = try fixture(chains: [chain], initialComplete: true)
        f.scheduler.markAttempt(walletId: f.wallet.metaId)
        await f.setup()
        f.observer.processChainSyncDidComplete(event: ChainSyncDidComplete(newOrUpdatedChains: [chain], removedChains: []))
        await f.tasks.drain()
        let calls = await f.scans.calls
        XCTAssertEqual(calls.first?.chainIds, [chain.chainId])
        XCTAssertTrue(f.registry.available.isEmpty)
    }

    func testAccountAddedScanRestrictsDiscoveryToTheNewAccountChain() async throws {
        let first = DiscoveryPipelineFixture.asset("first").chain
        let second = DiscoveryPipelineFixture.asset("second").chain
        let f = try fixture(chains: [first, second], initialComplete: true)
        let account = ChainAccountModel(chainId: second.chainId, accountId: Data(repeating: 3, count: 32), publicKey: Data(repeating: 3, count: 32), cryptoType: 0, ethereumBased: false)
        f.observer.scanAccountInfo(for: [account], wallet: f.wallet)
        await f.tasks.drain()
        let calls = await f.scans.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.chainIds, [second.chainId])
        XCTAssertEqual(calls.first?.trigger, .accountAdded)
    }

    func testAccountAddedCatalogFailureDoesNotInventAnEmptySuccessfulScan() async throws {
        let f = try fixture(chains: [], failure: URLError(.cannotLoadFromNetwork), initialComplete: true)
        f.observer.scanAccountInfo(for: [], wallet: f.wallet)
        await f.tasks.drain()
        let calls = await f.scans.calls
        XCTAssertTrue(calls.isEmpty)
    }

    func testWalletChangeDuringCatalogFetchCannotOverwriteSelectedWallet() async throws {
        let chain = DiscoveryPipelineFixture.asset("captured-wallet").chain
        let f = try fixture(chains: [chain])
        let entered = expectation(description: "Catalog fetch entered")
        await f.catalog.hold(onEnter: { entered.fulfill() })
        f.observer.setup()
        await fulfillment(of: [entered], timeout: 3)
        let replacement = AccountGenerator.generateMetaAccount()
        f.track(replacement)
        f.observer.update(wallet: replacement)
        await f.catalog.releasePending()
        await f.tasks.drain()
        try await f.registryChanges([.update(newItem: chain)])
        let calls = await f.scans.calls
        XCTAssertTrue(calls.contains { $0.walletId == f.wallet.metaId })
        XCTAssertEqual(calls.last?.walletId, replacement.metaId)
    }
}
